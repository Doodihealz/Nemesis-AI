"""Exercise the shipped duel decisions inside the game's FA Lua interpreter."""
import os
from pathlib import Path
import subprocess
import sys

root = Path(sys.argv[1])
strategy = (root/'lua/AI/NemesisStrategy.lua').read_text()
guard = strategy[strategy.index('local function living('):strategy.index('function ParagonOnline(')]


def check(name, body):
    code = '''
local n=0
local function test(value,description)
    assert(value,description)
    n=n+1
end
local brain={NemesisAI=true, M28Team=1,NemesisPersonality='nemesisai',path=true}
function brain:GetFactionIndex()return self.faction or 3 end
local enemy={}
local roster={friends={brain},active={brain},enemies={enemy}}
local M28Team={subreftoFriendlyActiveM28Brains='active',subreftoFriendlyHumanAndAIBrains='friends',
    subreftoEnemyBrains='enemies',tTeamData={roster}}
local M28Map={refbCanPathToEnemyBaseWithLand='path',iMapSize=1024}
local M28Overseer={refiDistanceToNearestEnemyBase='M28ODistToNearestEnemyBase',refbCloseToUnitCap='M28OCloseToUnitCap'}
local M28Conditions={}
local M28UnitInfo={refCategoryEngineer=1,refCategoryHydro=2,refCategoryLandFactory=3,refbSpecialMicroActive='M28UnitSpecialMicroActive',
    GetUnitPathingType=function() return 'Land' end, refCategoryTransport=4}
local categories={TECH1=1,LAND=1,STRUCTURE=10}
local tick=65
local function GetGameTimeSeconds() return tick end
local function EntityCategoryContains(category,id)
    return (category==1 and id=='worker') or (category==2 and id=='hydro') or (category==4 and id=='transport')
end
''' + guard + (root/'lua/AI/NemesisReclaim.lua').read_text() + '''
local function import(path)
    if string.find(path,'NemesisReclaim.lua',1,true) then return {Nearby=Nearby} end
    if string.find(path,'NemesisStrategy') then return {LandDuel=LandDuel,LandOwner=LandOwner,BuildReach=BuildReach} end
    if string.find(path,'M28Overseer') then return M28Overseer end
    if string.find(path,'M28Conditions') then return M28Conditions end
    error(path)
end
''' + body + "\nprint('PASS', '"+name+"', n)\n"
    subprocess.run([os.environ['VM'],'/dev/stdin'],input=code,text=True,check=True,timeout=15)


check('ownership and map gates', '''
local function eligible() return LandDuel(brain,M28Team,M28Map,M28Overseer) end
test(eligible(),'connected duel')
for _,name in {'friends','enemies'} do
    local saved=roster[name]
    roster[name]=nil
    test(not eligible(),'missing '..name)
    roster[name]=saved
    for _,index in {2,4} do
        roster[name][index]={}
        test(not eligible(),'extra '..name)
        roster[name][index]=nil
    end
end
for _,name in {'Human','M28Easy','NemesisSeaUntil','NemesisFallback','M28IsDefeated','NemesisRetired'} do
    brain[name]=true
    test(not eligible(),name)
    brain[name]=nil
end
brain.path=false
test(not eligible(),'island')
brain.path=nil
test(not eligible(),'unknown path')
brain.path=true
brain.NemesisPersonality='nemesisaiturtle'
test(not eligible(),'other personality')
brain.NemesisPersonality='nemesisai'
brain.NemesisAI=nil
test(not eligible(),'other AI')
brain.NemesisAI=true
M28Map.bIsCampaignMap=true
test(not eligible(),'campaign')
M28Map.bIsCampaignMap=nil
for _,k in {'bNoRushActive','bPacifistModeActive'} do
    M28Overseer[k]=true
    test(not eligible(),k)
    M28Overseer[k]=false
end
roster.active[2]={Human=true}
test(not eligible(),'shared control')
roster.active[2]=nil
test(eligible(),'restore')
''')


def block(module, signature):
    source = module.read_text()
    at = source.index(signature)
    start = source.rindex('\ndo\n', 0, at)
    return source[start:source.index('\nend\n', at)+5]


for prefix, ai in (('standalone',root/'lua/AI'),('mixed',root/'hook/mods/m28-variant/lua/AI')):
    dispatch = block(ai/'M28Air.lua','function NemesisWideFront(')
    room = block(ai/'M28Air.lua','    local capacity = GetTransportEngiCargoAndRemainingCapacity')
    room = room[room.index('    local function safeCoast('):]
    check(prefix+' cargo limits', '''
local M28Orders={bDontConsiderCombinedArmy=true}
local a={UnitId='transport',GetAIBrain=function() return brain end,IsUnitState=function() return false end}
local refbCombatDrop='M28ATrCmD'
local aboard,room=0,6
local function GetTransportEngiCargoAndRemainingCapacity() return aboard,room end
local island
local function GetIslandPlateauAndLandZoneForTransportToTravelTo() return island,7,8 end
a.GetAIBrain=function() return brain end
local zone=2
local function GetFarAwayLandZoneOnCurrentIslandForTransportToTravelTo() return zone,4,9 end
brain.M28ODistToNearestEnemyBase=520
do
''' + room + dispatch + '''
local function choose()
    local i,p,z=GetFarAwayLandZoneOnCurrentIslandForTransportToTravelTo(1,a)
    test(i==zone and p==4 and z==9,'destination must not change')
    local count,remaining=GetTransportEngiCargoAndRemainingCapacity(a,1)
    test(count==aboard,'actual crew')
    return remaining
end
island=1
local i,p,z=GetIslandPlateauAndLandZoneForTransportToTravelTo(1,a)
test(i==1 and p==7 and z==8,'original island')
test(choose()==6 and not a.NemesisShuttleTick,'speculative alternative')
island=nil
tick=tick+1
test(not GetIslandPlateauAndLandZoneForTransportToTravelTo(1,a),'no competing island')
test(choose()==2,'two workers')
a.NemesisLift={}
test(choose()==3,'three stops need three seats')
aboard=2
test(choose()==1,'one outstanding pickup')
aboard=3
test(choose()==0,'depart with three')
a.NemesisLift=nil
test(a.NemesisShuttlePlateau==4 and a.NemesisShuttleZone==9,'destination recorded')
aboard=1
test(choose()==1,'one seat left')
aboard=2
test(choose()==0,'ready')
aboard=4
test(choose()==0,'no negative seat count')
tick=tick+1
local count,remaining=GetTransportEngiCargoAndRemainingCapacity(a,1)
test(remaining==room,'unrelated request')
aboard=0
room=1
test(choose()==1,'physical capacity')
room=6
tick=tick+1
a.NemesisPickupTick=tick
test(choose()==1,'wreck recovery')
a.NemesisPickupTick=nil
tick=tick+1
a.M28ATrCmD=true
test(choose()==6,'M28ATrCmD')
a.M28ATrCmD=nil
a.M28UnitSpecialMicroActive=true
test(choose()==6,'defensive micro')
a.M28UnitSpecialMicroActive=nil
zone=nil
test(choose()==6,'no route')
zone=2
brain.M28ODistToNearestEnemyBase=100
test(choose()==6,'short walk')
brain.M28ODistToNearestEnemyBase=500
brain.M28OCloseToUnitCap=true
test(choose()==6,'unit cap')
brain.M28OCloseToUnitCap=false
brain.Human=true
test(choose()==6,'human')
brain.Human=nil
roster.enemies[2]={}
test(choose()==6,'more than one opponent')
roster.enemies[2]=nil
tick=600
test(choose()==6,'opening over')
''')
    air = (ai / 'M28Air.lua').read_text()
    ferry = air[air.index('    local function safeCoast('):air.index('    local islandDrop =')]
    eng = (ai / 'M28Engineer.lua').read_text()
    outpost = eng[eng.index('    local function outpostBuild('):eng.index('    local filter = FilterToAvailableEngineersByTech')]
    check(prefix+' island airfield', '''
local M28Orders={bDontConsiderCombinedArmy=true,subrefsOrderBlueprint=4}
local M28Economy={refiGrossMassBaseIncome='M28MassGrossIncome'}
local refbCombatDrop='M28ATrCmD'
local refActionBuildAirFactory=12
local base={0,0,0}
local pad={300,0,200}
local state={ModDPC=0.42}
local area={Subteam={state},Island=7,Midpoint=pad,SegCount=320,LZAdjWZ={1}}
local region={M28PlateauLandZones={area},M28IslandMexCount={[7]=0}}
M28Map.tAllPlateaus={region}
M28Map.subrefPlateauIslandMexCount='M28IslandMexCount'
M28Map.subrefPlateauLandZones='M28PlateauLandZones'
M28Map.subrefLZIslandRef='Island'
M28Map.subrefMidpoint='Midpoint'
M28Map.subrefLZTotalSegmentCount='SegCount'
M28Map.subrefAdjacentWaterZones='LZAdjWZ'
M28Map.subrefLZTeamData='Subteam'
M28Map.refiModDistancePercent='ModDPC'
M28Map.subrefbEnemiesInThisOrAdjacentLZ='NearbyEnemies'
M28Map.subrefiThreatEnemyGroundAA='EAATotal'
M28Map.subrefMexUnbuiltLocations='MexAvailLoc'
M28Map.subrefQueuedBuildings='QBByBP'
M28Map.subrefBuildingID=2
M28Map.GetPlayerStartPosition=function()return base end
M28Map.GetClosestPlateauOrZeroAndZoneToPosition=function()return 1,1 end
M28Team.refiLastFailedIslandAndZoneDropTime='M28TeamTrLstFailDByIZ'
M28Team.tAirSubteamData={{}}
M28UnitInfo.refCategoryAirFactory=7
M28UnitInfo.refCategoryNavalFactory=9
M28UnitInfo.refCategoryMex=8
M28UnitInfo.IsUnitValid=function(u)return u and not u.dead end
categories.COMMAND=0
categories.ENGINEER=1
categories.FACTORY=6
brain.M28AirSubteam=1
local NavUtils={GetLabel=function(_,p)return p==base and 1 or 7 end}
local M28Utilities={GetDistanceBetweenPositions=function(a,b)return a==b and 0 or 360 end,
    IsTableEmpty=function(t)return not t or not t[1] end}
M28Conditions.IsTargetNearActiveNukeTarget=function()return false end
M28Conditions.IsLocationInPlayableArea=function()return true end
local function DoesEnemyHaveAAThreatAlongPath()return brain.aa end
function brain:GetCurrentUnits()return 10 end
function brain:GetEconomyStored()return 2000 end
function brain:GetNumUnitsAroundPoint()return self.occupied or 0 end
local ship={UnitId='transport',cargo={},GetEntityId=function()return 15 end,
    GetPosition=function()return base end,IsIdleState=function(self)return not self.busy end,
    GetCargo=function(self)return self.cargo end}
local worker={UnitId='worker',GetAIBrain=function()return brain end,GetPosition=function()return pad end,
    IsUnitState=function()return false end, CanBuild=function()return true end, CanPathTo=function()return false end}
local mex={GetAIBrain=worker.GetAIBrain,GetPosition=worker.GetPosition,GetFractionComplete=function()return 1 end}
function brain:GetUnitsAroundPoint()return self.mine and {mex} or {} end
local function GetBlueprintAndLocationToBuild(b,u,act,cat,r,adj,origin)
    assert(b==brain and u==worker and origin==pad and act==12 and cat==7)
    return 'factory',pad
end
local function GetLocationToMoveForConstruction()return brain.move end
local function lastOrder()return worker.order end
local function canFund()return not brain.stall end
local function TrackEngineerAction(u,act,primary)assert(u==worker and act==12 and primary)end
M28Orders.IssueTrackedBuild=function(u,site,id)
    if not brain.reject then u.order={[4]=id} end
end
''' + ferry + outpost + '''
local function launch()
    brain.NemesisOutpostCheck=nil
    return outpostDrop(brain,ship,300)
end
local function denied(t,k,v)
    local old=t[k] t[k]=v test(not launch(),k) t[k]=old
end
denied(area,'Island',1)
denied(area,'SegCount',30)
denied(area,'LZAdjWZ',{})
denied(state,'ModDPC',0.8)
denied(state,'NearbyEnemies',true)
denied(state,'EAATotal',10)
denied(ship,'busy',true)
denied(ship,'cargo',{worker})
denied(brain,'aa',true)
denied(brain,'occupied',1)
denied(brain,'Human',true)
denied(M28Map,'bIsCampaignMap',true)
denied(region.M28IslandMexCount,7,2)
denied(roster,'M28TeamTrLstFailDByIZ',{[7]={290}})
local id,p,z=launch()
test(id==7 and p==1 and z==1,'safe unused island')
ship.cargo={worker}
brain.aa=true
test(not outpostDrop(brain,ship,312),'unsafe on pickup')
brain.NemesisIslandFlight=nil brain.aa=nil ship.cargo={}
test(launch()==7,'retry fixture')
ship.cargo={{UnitId='tank'}}
test(not outpostDrop(brain,ship,314),'unrelated cargo')
brain.NemesisIslandFlight=nil ship.cargo={}
test(launch()==7,'next mission')
ship.cargo={worker}
test(outpostDrop(brain,ship,314)==7 and outpostDrop(brain,ship,375)==7,'retain in flight')
ship.cargo={}
test(not outpostDrop(brain,ship,380),'no repeat pickup')
ship.cargo={worker}
test(not outpostDrop(brain,ship,382),'no redirect after landing')
tick=380
local av,used={{worker}, {}, {}},{}
local function build()
    state.NemesisFieldCheck=nil
    return outpostBuild(area,state,1,av,used)
end
brain.move=base test(not build(),'no return walk') brain.move=nil
brain.stall=true test(not build(),'no unfinanced build') brain.stall=nil
worker.order={[4]='factory'} brain.reject=true
test(not build() and av[1][1]==worker and not used[1],'rejected order retains worker')
brain.reject=nil
test(build() and used[1]==worker and not av[1][1],'track airfield')
av[1]={worker}
test(not build(),'one project')
brain.NemesisIslandFlight=nil brain.NemesisOutpostOrdered=nil
test(not build(),'no friendly income here')
brain.mine=true area.MexAvailLoc={pad}
test(not build(),'mex before factory')
area.MexAvailLoc=nil
state.QBByBP={{[2]='factory'}}
local old=EntityCategoryContains
EntityCategoryContains=function(c,id)return c==6 and id=='factory' or old(c,id) end
test(not build(),'existing queued factory')
state.QBByBP=nil
brain.stall=true brain.M28MassGrossIncome=3
test(not build(),'reserve for ordinary expansion')
brain.stall=nil
test(build(),'ordinary resource expansion')
''')
    order=block(ai/'M28Orders.lua','local function clearApron(')
    check(prefix+' factory exit', '''
__blueprints={hydro={Physics={SkirtSizeX=6,SkirtSizeZ=6}}}
local function GetSurfaceHeight() return 3 end
local bDontConsiderCombinedArmy=true
local free=true
local factory={RollOffPoint={-2.75,0,0.35},GetAIBrain=function() return brain end,GetPosition=function() return {0,0,0} end,
    IsUnitState=function(self,state) return state=='Building' and not self.idle end}
local unit={UnitId='worker',GetAIBrain=function() return brain end,
    GetPosition=function() return {-3,0,0} end,GetBlueprint=function() return {Footprint={SizeX=1,SizeZ=1},Economy={MaxBuildDistance=5}} end,
    IsUnitState=function(self,k) return self[k] end}
brain.GetUnitsAroundPoint=function(self,cat,p,r,side)
    test(side=='Ally','allied units only')
    if cat==3 then return {factory} end
    return free and {} or {unit}
end
local canPath,inside=true,true
local M28Utilities={GetDistanceBetweenPositions=function(a,b) return math.sqrt((a[1]-b[1])*(a[1]-b[1])+(a[3]-b[3])*(a[3]-b[3])) end,
 NavUtils={CanPathTo=function() return canPath end}}
M28Conditions.IsLocationInPlayableArea=function(p) return inside end
local site={-2,0,-10}
local issued
local function IssueTrackedBuild(u,p,id,q,d,o) issued='build' return true end
local function IssueTrackedMoveAndBuild(u,p,id,m,t,q,d,o)
    test(u==unit and p==site and id=='hydro' and not q and not o,'reservation preserved')
    test(m[3]<-2 and m[2]==3,'step toward work')
    issued='clear'
    return true
end
''' + order + '''
local function expect(action,desc,queue,override,bp)
    issued=nil
    test(IssueTrackedBuild(unit,site,bp or 'hydro',queue,desc,override),'forwarded return')
    test(issued==action,desc)
end
expect('clear','active exit')
expect('build','queued build',true)
expect('build','micro override',false,true)
expect('build','ordinary economy',false,false,'pgen')
for _,key in {'M28UnitSpecialMicroActive','Building','Repairing'} do
    unit[key]=true
    expect('build',key)
    unit[key]=nil
end
free=false
expect('build','occupied')
free=true
canPath=false
expect('build','unreachable')
canPath=true
inside=false
expect('build','boundary')
inside=true
factory.idle=true
expect('build','idle line')
factory.idle=nil
factory.Dead=true
expect('build','dead line')
factory.Dead=nil
factory.RollOffPoint={0,0,3}
expect('build','other face')
factory.RollOffPoint={-3,0,0}
site[3]=-30
expect('build','distant hydro')
site[3]=-10
brain.Human=true
expect('build','human')
brain.Human=nil
tick=240
expect('build','opening over')
''')
    check(prefix+' viable destinations', '''
local M28Orders={bDontConsiderCombinedArmy=true}
local M28Utilities={
    IsTableEmpty=function(t) return not t or not t[1] end,
    GetDistanceBetweenPositions=function(a,b) return math.abs(a[1]-b[1]) end
}
local function GetFarAwayLandZoneOnCurrentIslandForTransportToTravelTo() end
local aa,occupied=false,false
local function DoesEnemyHaveAAThreatAlongPath() return aa end
brain.GetUnitsAroundPoint=function(self,cat,point,r,side)
    test(cat==8 and side=='Ally' and r==2 and point[1]==354,'query individual friendly markers')
    return occupied and {brain} or {}
end
brain.M28ODistToNearestEnemyBase=800
M28UnitInfo.refCategoryMex=8
M28Team.reftTransportFarAwaySameIslandPlateauLandZoneDropShortlist='M28TeamAirTransCurIslShortlist'
M28Team.refiLastFailedIslandAndZoneDropTime='M28TeamTrLstFailDByIZ'
M28Map.subrefLZIslandRef='Island'
M28Map.subrefLZTeamData='Subteam'
M28Map.subrefLZOrWZMexLocations='MexLoc'
M28Map.subrefMidpoint='Midpoint'
M28Map.subrefPlateauLandZones='M28PlateauLandZones'
M28Map.reftClosestEnemyBase='ClosestEB'
M28Map.subrefbDangerousEnemiesInThisLZ='HasDangEnemy'
M28Map.subrefbPacifistArea='PacAre'
M28Map.subrefTEngineersTravelingHere='EUnitsTrav'
local intel={}
local zone={Island=4,Midpoint={350,0,0},Subteam={intel},MexLoc={{354,0,0}}}
M28Map.tAllPlateaus={{M28PlateauLandZones={{Island=4,Subteam={{ClosestEB={800,0,0}}}},zone}}}
M28Map.GetPlayerStartPosition=function() return {0,0,0} end
M28Map.GetClosestPlateauOrZeroAndZoneToPosition=function() return 1,1 end
''' + dispatch + '''
test(not NemesisLongWalk(brain),'no eligible expedition')
roster.M28TeamAirTransCurIslShortlist={{1,2}}
test(NemesisLongWalk(brain),'safe distant site')
roster.M28TeamTrLstFailDByIZ={[4]={[2]=tick-15}}
test(not NemesisLongWalk(brain),'recent failed trip')
roster.M28TeamTrLstFailDByIZ=nil
occupied=true
test(not NemesisLongWalk(brain),'allied extractor')
occupied=false
aa=true
test(not NemesisLongWalk(brain),'anti-air')
aa=false
intel.EUnitsTrav={brain}
test(not NemesisLongWalk(brain),'engineer already walking')
intel.EUnitsTrav=nil
intel.HasDangEnemy=true
test(not NemesisLongWalk(brain),'enemy presence')
intel.HasDangEnemy=nil
zone.Island=3
test(not NemesisLongWalk(brain),'island operation')
zone.Island=4
zone.Midpoint[1]=46
test(not NemesisLongWalk(brain),'short walk')
zone.Midpoint[1]=460
test(not NemesisLongWalk(brain),'deep in enemy territory')
zone.Midpoint[1]=350
zone.MexLoc={}
test(not NemesisLongWalk(brain),'no deposits')
''')

# Use real field names for constants folded by the runtime optimizer.
for layout,ai in (('standalone',root/'lua/AI'),('mixed',root/'hook/mods/m28-variant/lua/AI')):
    edge=block(ai/'M28Engineer.lua','local choose = GetEngineerToReclaimNearbyArea')
    check(layout+' rejected area orders', """
categories.COMMAND=0 categories.SUBCOMMANDER=0 categories.EXPERIMENTAL=0 categories.POD=0
local refiAssignedAction='M28EngAssignedAction'
local refbPrimaryBuilder='M28EngPrimaryBuilder'
local refActionReclaimArea=3
local cleared, calls=0,0
local M28Orders={bDontConsiderCombinedArmy=true,reftiLastOrders='M28OrdersLastOrders',
    subrefiOrderType=1,subrefoOrderUnitTarget=3,refiOrderIssueReclaim=6,
    IssueTrackedClearCommands=function(u) cleared=cleared+1 end}
local function GetEngineerToReclaimNearbyArea(u,priority,state,p,z,e,n,m,w,answer)
    calls=calls+1
    assert(priority==7 and p==2 and z==5 and m==37)
    return answer
end
function M28Conditions.IsLocationInPlayableArea(p)
    return p[1]>=0 and p[1]<1024 and p[3]>=0 and p[3]<1024
end
local prop={CachePosition={1008.5,0,1028.5}}
local record={[1]=6,[3]=prop}
local u={UnitId='worker',M28EngAssignedAction=3,M28OrdersLastOrders={record},queue={}}
function u:GetAIBrain() return brain end
function u:IsIdleState() return true end
function u:IsPaused() return self.paused end
function u:IsUnitState(s) return self[s] end
function u:GetCommandQueue() return self.queue end
""" + edge + """
local function run(water,result)
    return GetEngineerToReclaimNearbyArea(u,7,{},2,5,false,false,37,water,result)
end
test(not run(false,true) and cleared==1,'rejected outside map returns worker')
for _,pos in {{1027,0,1},{3,0,-0.1},{-0.1,0,9}} do
    prop.CachePosition=pos
    test(not run(false,true),'all edges')
end
local before=cleared
prop.CachePosition={1023.5,0,1022}
test(run(false,true),'legal edge rock')
prop.CachePosition={999,0,1028.5}
test(run(true,true),'water assignment')
test(not run(false,nil),'no stock order')
for _,flag in {'paused','M28EngPrimaryBuilder','Attached','M28UnitSpecialMicroActive'} do
    u[flag]=true test(run(false,true),flag) u[flag]=nil
end
brain.NemesisAI=false test(run(false,true),'other AI') brain.NemesisAI=true
roster.enemies[4]={} test(run(false,true),'team game') roster.enemies[4]=nil
u.queue[1]={} test(run(false,true),'real queue') u.queue[1]=nil
u.M28OrdersLastOrders[2]={} test(run(false,true),'tracked queue') u.M28OrdersLastOrders[2]=nil
u.M28EngAssignedAction=9 test(run(false,true),'upgrade') u.M28EngAssignedAction=3
record[1]=4 test(run(false,true),'another order') record[1]=6
M28Orders.bDontConsiderCombinedArmy=false test(run(false,true),'uncontrolled')
test(cleared==before and calls==18,'no other command was cleared')
""")

for layout,ai in (('standalone',root/'lua/AI'),('mixed',root/'hook/mods/m28-variant/lua/AI')):
    assist=block(ai/'M28Engineer.lua','local function eligible(u,brain,now)')
    check(layout+' spare workers', """
tick=1200
categories.NAVAL=0
categories.COMMAND=0 categories.SUBCOMMANDER=0 categories.EXPERIMENTAL=0 categories.POD=0
categories.ENGINEER=20 categories.SCOUT=10 categories.HYDROCARBON=50
M28UnitInfo.refCategoryAirFactory=5 M28UnitInfo.refCategoryMex=6 M28UnitInfo.refCategoryPower=7
M28UnitInfo.refCategoryMassFab=8 M28UnitInfo.refCategoryMassStorage=9
M28UnitInfo.refiTimeLastTriedRetreating='M28UnitTimeLstRetr'
M28UnitInfo.IsUnitValid=function(u) return u and not u.Dead end
M28Map.subrefbPacifistArea='PacAre' M28Map.subrefLZbSharedHumanBase='SHmCr'
M28Map.refiEnemyAirToGroundThreat='EnA2GT' M28Map.subrefbDangerousEnemiesInThisLZ='HasDangEnemy'
local refiAssignedAction='M28EngAssignedAction'
local refbPrimaryBuilder='M28EngPrimaryBuilder'
local refiPlateauAndZoneTravelingBeforeTempReclaimOrder='M28EngTrZT'
local refbDontIncludeAsPartCompleteBuildingForConstruction='M28EngActiveShdD'
local refActionRepairUnit,refActionAssistUpgrade,refActionAssistAirFactory,refActionAssistLandFactory=69,61,19,72
local function action(order)
    return function(u,t,queue,reason,override)
        assert(not queue and not override and reason=='NemAssist')
        if not u.reject then u.queue[1]={} end
        u.M28OrdersLastOrders={{[1]=order,[3]=t}}
    end
end
local M28Orders={bDontConsiderCombinedArmy=true,reftiLastOrders='M28OrdersLastOrders',
    subrefiOrderType=1,subrefoOrderUnitTarget=3,refiOrderIssueRepair=8,refiOrderIssueGuard=7,
    IssueTrackedGuard=action(7),IssueTrackedRepair=action(8)}
local M28Utilities={GetDistanceBetweenPositions=function() return 23 end}
local NavUtils={CanPathTo=function() return not brain.block end}
local function NemesisBuilderExposed() return brain.danger end
function M28Conditions.IsTargetNearActiveNukeTarget() return brain.nuke end
function M28Conditions.IsLocationInPlayableArea() return true end
__blueprints={}
local function make(id)
    local u={queue={},UnitId=id}
    function u:GetAIBrain() return self.owner or brain end
    function u:IsUnitState(s) return self[s] end
    function u:IsPaused() return self.paused end
    function u:IsIdleState() return not self.busy end
    function u:GetFocusUnit() return self.focus end
    function u:GetCommandQueue() return self.queue end
    function u:GetPosition() return {45,0,50} end
    function u:GetFractionComplete() return self.fraction or 1 end
    function u:GetGuards() return self.guards end
    return u
end
local u,t=make('worker'),make('project')
t.fraction=0.25
function brain:GetEconomyStored(k) return self[k] or 8000 end
function brain:GetEconomyStoredRatio(k) return 0.5 end
function brain:GetEconomyTrend(k) return self.trend or 0 end
function brain:GetUnitsAroundPoint() return {t} end
local assigned=0
local function TrackEngineerAction(unit,action,p,priority,a,b,spare)
    assert(spare and priority==100)
    assigned=assigned+1 unit.job=action
end
local function UpdateSpareEngineerNumber(state,spares) state.reported=true end
local function ConsiderLandOrWaterZoneEngineerAssignment(area,state,team,p,z,list,water)
    if not state.skip then UpdateSpareEngineerNumber(state,{list}) end
end
""" + assist + """
local function run(s,water,list)
    s=s or {}
    assigned=0 u.job=nil
    ConsiderLandOrWaterZoneEngineerAssignment({},s,1,1,4,list or {u},water)
    assert(not s.NemesisReviewSpare)
    u.queue={}
    return assigned
end
local s={}
test(run(s)==1 and u.job==69 and s.reported,'complete resource project')
test(run(s)==0,'four second budget')
tick=tick+4 test(run(s)==1,'new budget')
t.fraction=1 t.Upgrading=true test(run()==1 and u.job==61,'assist upgrade')
t.Upgrading=nil
test(run()==0,'no project')
t.fraction=.6
test(run({skip=true})==0,'no spare review')
test(run({SHmCr=true})==0 and run({EnA2GT=3})==0 and run({HasDangEnemy=true})==0,'zone safety')
test(run({},true)==0,'water')
for _,k in {'M28EngAssignedAction','M28EngPrimaryBuilder','M28EngTrZT','M28UnitSpecialMicroActive',
        'paused','busy','focus','Attached','Capturing','reject'} do
    u[k]=true test(run()==0,k) u[k]=nil
end
u.M28UnitTimeLstRetr=tick-1 test(run()==0,'retreat') u.M28UnitTimeLstRetr=nil
u.queue={{}} test(run()==0,'player queue')
t.guards={1,2,3} test(run()==0,'saturated project') t.guards=nil
t.owner=enemy test(run()==0,'other owner') t.owner=nil
for _,k in {'block','danger','nuke'} do
    brain[k]=true test(run()==0,k) brain[k]=nil
end
brain.trend=-500 test(run()==0,'resource stall') brain.trend=nil
brain.MASS=0 test(run()==0,'empty mass') brain.MASS=nil
brain.NemesisAI=false test(run()==0,'other AI') brain.NemesisAI=true
test(run({},false,{u,make('worker'),make('worker'),make('worker')})==3,'bounded work')
""")

for layout,ai in (('standalone',root/'lua/AI'),('mixed',root/'hook/mods/m28-variant/lua/AI')):
    planner=block(ai/'M28Air.lua','function NemesisExpansionPlan(')
    check(layout+' expansion circuit', """
local home={0,0,0}
local M28Orders={bDontConsiderCombinedArmy=true}
local M28Utilities={GetDistanceBetweenPositions=function(a,b)
    local dx,dz=a[1]-b[1],a[3]-b[3]
    return math.sqrt(dx*dx+dz*dz)
end,IsTableEmpty=function(t) return not t or not next(t) end}
local refbCombatDrop='M28ATrCmD'
local function GetIslandPlateauAndLandZoneForTransportToTravelTo() return 99 end
local aa=false
local function IsThereAAInZone(t) return t.aa end
local function DoesEnemyHaveAAThreatAlongPath() return aa end
local function GetTerrainHeight() return 0 end
local function GetSurfaceHeight() return 0 end
M28UnitInfo.IsUnitValid=function(u) return not u.Dead end
M28Team.refiLastFailedIslandAndZoneDropTime='failed'
function M28Conditions.IsTargetNearActiveNukeTarget() return brain.nuke end
function M28Conditions.IsLocationInPlayableArea() return true end
function brain:GetUnitsAroundPoint(c,p,r,alliance) assert(alliance=='Ally') return {p.occupied} end
function M28Map.GetPlayerStartPosition() return home end
function M28Map.GetClosestPlateauOrZeroAndZoneToPosition(p) return p.plateau or 1,1 end
M28Map.subrefPlateauLandZones='M28PlateauLandZones' M28Map.subrefLZTeamData='Subteam'
M28Map.subrefPlateauIslandMexCount='M28IslandMexCount' M28Map.subrefLZIslandRef='Island'
M28Map.reftClosestEnemyBase='ClosestEB' M28Map.subrefLZbCoreBase='ZCore'
M28Map.subrefThreatEnemyStructureTotalMass='ESTM'
local markers={{160,0,5,plateau=2},{177,0,135,plateau=3},{16,0,221,plateau=4}}
M28Map.tMassPoints=markers
M28Map.tAllPlateaus={}
for i=1,4 do
    local state={ClosestEB={600,0,480}}
    M28Map.tAllPlateaus[i]={M28PlateauLandZones={{Subteam={state},Island=i}},M28IslandMexCount={[i]=i==1 and 4 or 1}}
end
""" + planner + """
local function review()
    tick=tick+11
    return NemesisExpansionPlan(brain)
end
local route=review()
test(route and route[3] and route[1].p~=route[3].p and route[2].p~=route[3].p,'three islands')
local state=route[1].state
for _,flag in {'ZCore','aa','ESTM'} do
    state[flag]=1 test(not review(),flag) state[flag]=nil
end
markers[3].occupied=true test(not review(),'claimed') markers[3].occupied=nil
markers[3].plateau=2 test(not review(),'same zone') markers[3].plateau=4
aa=true test(not review(),'blocked crossing') aa=false
brain.nuke=true test(not review(),'nuclear hazard') brain.nuke=nil
M28Overseer.bNoRushActive=true test(not review(),'no rush') M28Overseer.bNoRushActive=false
M28Map.bIsCampaignMap=true test(not review(),'campaign') M28Map.bIsCampaignMap=nil
local a={UnitId='transport',GetAIBrain=function()return brain end,GetCargo=function()return {} end}
route=review()
route.expires=tick+100
brain.NemesisLiftOrder=route
local assign=GetIslandPlateauAndLandZoneForTransportToTravelTo
a.M28ATrCmD=true test(assign(1,a)==99,'combat transport') a.M28ATrCmD=false
test(assign(1,a)==1 and route.ship==a and a.NemesisLift==route,'tiny islands assemble over home')
local other={UnitId='transport',GetAIBrain=a.GetAIBrain,GetCargo=a.GetCargo}
test(assign(1,other)==99,'no duplicate purchase assignment')
a.Dead=true
test(assign(1,other)==99 and not brain.NemesisLiftOrder,'lost ship')
tick=400 test(not review(),'opening ended')
""")

    scatter=block(ai/'M28Orders.lua','local function extraStop(')
    check(layout+' selective drops', """
categories.COMMAND=0 categories.SUBCOMMANDER=0 categories.POD=0
M28UnitInfo.refCategoryMex=7
M28UnitInfo.IsUnitValid=function(u) return u and not u.Dead end
local M28Air={refiTargetPlateauForDrop='M28TrnTgPlt',refiTargetZoneForDrop='M28TrnTgLZ',
    refiTargetIslandForDrop='M28TrnTgIsl',refbCombatDrop='M28ATrCmD',
    NemesisWideFront=function() return not brain.small end,
    DoesEnemyHaveAAThreatAlongPath=function(team,p,z,r,f) return z==brain.aa end}
local M28Utilities={GetDistanceBetweenPositions=function(a,b) return math.abs(a[1]-b[1]) end,
    IsTableEmpty=function(t) return not t or not next(t) end}
M28Map.subrefbPacifistArea='PacAre' M28Map.subrefLZbSharedHumanBase='SHmCr'
M28Map.refiEnemyAirToGroundThreat='EnA2GT' M28Map.subrefbDangerousEnemiesInThisLZ='HasDangEnemy'
M28Map.subrefLZIslandRef='Island' M28Map.subrefTThreatEnemyCombatTotal='ECTotal'
M28Map.subrefTEngineersTravelingHere='EUnitsTrav' M28Map.reftClosestEnemyBase='ClosestEB'
local area,intel={Island=4},{ClosestEB={800,0,0}}
local home,goal,midway={0,0,0},{320,0,0},{170,0,0}
M28Map.tMassPoints={home,midway,goal}
function M28Map.GetClosestPlateauOrZeroAndZoneToPosition(point)
    return 1,point==home and 1 or (point==goal and 3 or 2)
end
function M28Map.GetPlayerStartPosition() return home end
function M28Map.GetLandOrWaterZoneData() return area,intel end
function M28Conditions.IsTargetNearActiveNukeTarget() return brain.nuke end
function M28Conditions.IsLocationInPlayableArea() return true end
function brain:GetUnitsAroundPoint() return {brain.occupied} end
local function GetTerrainHeight() return 0 end
local function GetSurfaceHeight() return brain.water or 0 end
local bDontConsiderCombinedArmy=true
local function make(id)
    local u={queue={},UnitId=id}
    function u:GetAIBrain() return self.owner or brain end
    function u:IsUnitState(s) return self[s] end
    function u:GetCommandQueue() return self.queue end
    function u:GetPosition() return home end
    function u:GetCargo() return self.cargo end
    return u
end
local t,a,b=make('transport'),make('worker'),make('worker')
a.Attached=true b.Attached=true t.TransportUnloading=true
t.NemesisShuttleTick=tick t.NemesisShuttlePlateau=1 t.NemesisShuttleZone=3
t.M28TrnTgPlt=1 t.M28TrnTgLZ=3 t.M28TrnTgIsl=4 t.cargo={a,b}
local function WaitTicks() end
local pending
local function ForkThread(fn,transport,u,owner) pending=function() fn(transport,u,owner) end end
local function IssueTrackedClearCommands(unit) assert(unit==t) t.queue={} end
local function IssueClearCommands(list) list[1].queue={} end
local middle={260,0,0}
local function IssueTransportUnload(list,p)
    assert(list[1]==t and p==goal)
    table.insert(t.queue,{commandType=24,x=p[1],z=p[3]})
end
local function IssueTransportUnloadSpecific(list,cat,p)
    assert((p==midway or p==middle) and list[1]==t)
    if brain.refused then return end
    t.queue={{commandType=25}}
    for _,u in t.cargo do u.queue={{commandType=25}} end
    return true
end
local function IssueTrackedTransportUnload(u,p,d,q,r,o)
    assert(u==t and (p==goal or p==home or p==middle))
    if not q then u.queue={} end
    table.insert(u.queue,{commandType=24,x=p[1],z=p[3]})
    return 'delivered'
end
""" + scatter + """
local function run(reason,queue,override)
    t.queue={} t.NemesisStops=nil pending=nil
    local result=IssueTrackedTransportUnload(t,goal,10,queue,reason or 'TRLZUnlP1I4Z3',override)
    assert(result=='delivered' and t.queue[table.getn(t.queue)].commandType==24)
    return t.queue[1].commandType==25
end
test(run() and a.queue[1] and not b.queue[1] and t.NemesisStops.expires>tick,'two stops')
pending() test(not a.queue[1],'clear passenger copy after dispatch')
test(run(),'another flight')
a.queue[2]={commandType=2} pending() test(a.queue[2],'preserve new orders') a.queue={}
test(not run('EmergBDr') and not run(nil,true) and not run(nil,false,true),'override, emergency or queued')
t.cargo={a} test(not run(),'single passenger') t.cargo={a,b}
b.owner=enemy test(not run(),'foreign passenger') b.owner=nil
b.queue={{}} test(not run() and b.queue[1],'busy passenger') b.queue={}
b.UnitId='tank' test(not run(),'combat unit') b.UnitId='worker'
t.NemesisIslandTick=tick test(not run(),'island flight') t.NemesisIslandTick=nil
for _,k in {'M28ATrCmD','M28UnitSpecialMicroActive','NemesisCargo'} do t[k]=true test(not run(),k) t[k]=nil end
for _,k in {'nuke','occupied','small','refused'} do brain[k]=true test(not run(),k) brain[k]=nil end
brain.water=5 test(not run(),'underwater') brain.water=nil
for _,k in {'SHmCr','HasDangEnemy','EUnitsTrav','EnA2GT','ECTotal'} do
    intel[k]=k=='EUnitsTrav' and {1} or 2 test(not run(),k) intel[k]=nil
end
for _,z in {1,2} do brain.aa=z test(not run(),'anti-air on leg') end
brain.aa=nil area.Island=3 test(not run(),'wrong island')
local c=make('worker')
local blocked
function M28Air.NemesisClearLeg(owner,origin,site)
    assert(owner==brain)
    return blocked~=site.point and blocked~='all'
end
function M28Air.NemesisReserveStop() return brain.reserve end
local function start()
    a.Attached=true b.Attached=true c.Attached=true
    t.cargo={a,b,c}
    a.queue={} b.queue={} c.queue={}
    local sites={{point=midway},{point=middle},{point=goal,p=1,z=3,island=4},ship=t,expires=tick+70}
    t.NemesisLift=sites brain.NemesisLiftOrder=sites
    return run()
end
local function landed()
    pending()
    a.Attached=false
    t.cargo={b,c}
    table.remove(t.queue,1)
end
test(start() and a.queue[1] and not b.queue[1] and not c.queue[1],'one first passenger')
test(not brain.NemesisLiftOrder and not t.NemesisLift,'one launch only')
landed()
NemesisNextStop(t,t.NemesisStops,t.queue)
test(t.queue[1].commandType==25 and b.queue[1] and not c.queue[1] and t.queue[2].x==goal[1],'second passenger then final')
pending()
test(not b.queue[1] and not t.NemesisStops.nextSite,'no repeated second leg')
for _,reason in {'rerouted','danger','other order','passenger busy','special micro'} do
    assert(start())
    landed()
    if reason=='rerouted' then t.queue[1].x=400
    elseif reason=='danger' then blocked=middle
    elseif reason=='other order' then t.queue[2]={commandType=2}
    elseif reason=='special micro' then c.M28UnitSpecialMicroActive=true
    else c.queue={{commandType=2}} end
    local saved=t.queue
    NemesisNextStop(t,t.NemesisStops,t.queue)
    test(t.queue==saved and t.queue[1].commandType==24,reason)
    c.M28UnitSpecialMicroActive=nil blocked=nil
end
blocked=midway
test(start() and t.NemesisStops.stop==middle and not t.NemesisStops.nextSite,'skip occupied first')
blocked=middle
test(start() and t.NemesisStops.stop==midway and not t.NemesisStops.nextSite,'skip unsafe second')
brain.reserve={point=middle,p=1,z=3,island=4}
test(start() and t.NemesisStops.nextSite and t.NemesisStops.finish==brain.reserve,'third stop after replacement')
brain.reserve=nil
blocked='all'
test(not start() and t.queue[1].x==home[1],'return when all stops close')
""")

for layout,ai in (('standalone',root/'lua/AI'),('mixed',root/'hook/mods/m28-variant/lua/AI')):
    air=(ai/'M28Air.lua').read_text()
    start=air.index("        if free[1] and EntityCategoryContains(category,'ura0107')")
    protection=air[start:air.index('        return free, low, busy, special',start)]
    check(layout+' shuttle rechecks', """
local refbCombatDrop='M28ATrCmD'
local team=1
local category=4
local function EntityCategoryContains() return true end
local redirected=0
local M28Orders={bDontConsiderCombinedArmy=true}
local intel,area={},{}
M28Map.subrefbDangerousEnemiesInThisLZ='HasDangEnemy'
M28Map.subrefTThreatEnemyCombatTotal='ECTotal' M28Map.refiEnemyAirToGroundThreat='EnA2GT'
function M28Map.GetLandOrWaterZoneData() return area,intel end
local function IsThereAAInZone() return intel.aa end
function M28Conditions.IsTargetNearActiveNukeTarget() return intel.nuke end
local goal={30,0,40}
local t={active=25,loaded=true}
function t:GetCargo() return {self.loaded} end
function t:GetCommandQueue() return {{commandType=self.active},{commandType=24}} end
function t:GetAIBrain() return brain end
function M28Orders.IssueTrackedTransportUnload(u,p,d,q,reason,o)
    assert(u==t and p==goal and d==nil and not q and reason=='NemSkip' and not o)
    redirected=redirected+1
end
local function run(expires)
    local free,busy={t},{}
    t.NemesisStops={expires=expires or tick+80,owner=brain,stop={10,0,20},goal=goal}
    redirected=0
""" + protection + """
    return busy[1]==t and not free[1]
end
test(run() and redirected==0,'keep itinerary and emergency checks')
for _,k in {'HasDangEnemy','ECTotal','EnA2GT','aa','nuke'} do
    intel[k]=8 test(run() and redirected==1,k) intel[k]=nil
end
intel.ECTotal=3 test(run() and redirected==0,'low threat without air danger') intel.ECTotal=nil
intel.nuke=true
t.active=24 test(run() and redirected==0,'already departed')
t.active=25 t.M28ATrCmD=true test(not run() and redirected==0,'combat')
t.M28ATrCmD=nil t.M28UnitSpecialMicroActive=true test(not run(),'micro')
t.M28UnitSpecialMicroActive=nil t.loaded=nil test(not run(),'empty')
t.loaded=true test(not run(tick),'timeout')
M28Orders.bDontConsiderCombinedArmy=false test(not run() and redirected==0,'uncontrolled')
""")

for layout,ai in (('standalone',root/'lua/AI'),('mixed',root/'hook/mods/m28-variant/lua/AI')):
    engineer = (ai/'M28Engineer.lua').read_text()

    opening = engineer[engineer.index('    function NemesisOpeningStep('):engineer.index('    local function powerReserve(')]
    check(layout+' opening power and expansion', """
local refActionBuildPower,refActionBuildMex,refActionBuildHydro=4,1,2
local function separatedStart() return false end
local M28Utilities={GetDistanceBetweenPositions=function(site) return site end,
    GetTravelDistanceBetweenPositions=function(home,site) return site end}
M28Map.subrefLZbCoreBase='ZCore' M28Map.subrefLZbSharedHumanBase='SHmCr'
M28Map.subrefbDangerousEnemiesInThisLZ='HasDangEnemy'
M28Map.subrefLZOrWZMexLocations='MexLoc' M28Map.subrefHydroLocations='HydroLoc'
M28UnitInfo.refCategoryT1Power=4 M28UnitInfo.refCategoryMex=5 M28UnitInfo.refFactionCybran=3
function M28UnitInfo.IsUnitValid() return true end
local state={ZCore=true}
local data={MexLoc={8,10,20,30},HydroLoc={91}}
function M28Map.GetPlayerStartPosition() return {0,0,0} end
function M28Map.GetLandOrWaterZoneData() return data,state end
local function building(fraction)
    return {GetAIBrain=function()return brain end,GetFractionComplete=function()return fraction end}
end
local power={building(1),building(1)}
function brain:GetUnitsAroundPoint(cat) return cat==4 and power or {} end
function brain:GetCurrentUnits(cat) assert(cat==3) return 1 end
function brain:GetEconomyStored() return self.bank or 500 end
roster.enemies[2]={}
M28Map.iMapSize=256
brain.NemesisCloseFront=false
""" + opening + """
local function start()
    brain.NemesisOpening=nil
    brain.NemesisOpeningDone=nil
    return NemesisOpeningStep(brain)
end
data.MexLoc[4]=31 test(start()==1,'fourth deposit outside core') data.MexLoc[4]=30
data.HydroLoc[1]=90 test(start()==1,'local hydro has priority') data.HydroLoc[1]=91
brain.NemesisCloseFront=true test(start()==1,'immediate rush')
brain.NemesisCloseFront=nil test(start()==1,'no outnumbered opening')
brain.NemesisCloseFront=false
state.HasDangEnemy=true test(not start() and not brain.NemesisOpeningDone,'danger') state.HasDangEnemy=nil
brain.Human=true test(not start() and not brain.NemesisOpeningDone,'delegated') brain.Human=nil
brain.NemesisAI=false test(not start() and not brain.NemesisOpeningDone,'stock') brain.NemesisAI=true
for _,faction in {1,2,4} do
    brain.faction=faction
    test(start()==1,'preserve other faction '..faction)
end
brain.faction=3

test(start()==4,'third generator before expanding')
power[3]=building(0.5)
tick=tick+1
local job,site=NemesisOpeningStep(brain)
test(job==4 and site==power[3],'finish the pending generator')
power[3]=building(1)
tick=tick+1
test(NemesisOpeningStep(brain)==1,'resume expansion')
power[3]=nil brain.bank=100
test(not start() and brain.NemesisOpeningDone,'release a stalled queue')
brain.bank=500
test(start()==4,'retry fresh plan')
tick=tick+19
test(not NemesisOpeningStep(brain) and brain.NemesisOpeningDone,'release a blocked generator')
""")

    gun = engineer[engineer.index('    local function allowFirstGun('):engineer.index('    function NemesisOpeningStep(')]
    start=engineer.index('    ConsiderActionToAssign = function(action, tech, bp, extra, skipDemand, additive, priority,')
    dispatch=engineer[start:engineer.index('    local reclaimers =',start)]
    check(layout+' first defensive gun', """
M28Map.subrefbPacifistArea='PacAre'
M28Map.subrefLZbSharedHumanBase='SHmCr'
M28Map.subreftoLZOrWZAlliedUnits='Allies'
M28UnitInfo.refCategoryPD=31
local M28Utilities={IsTableEmpty=function(t) return next(t)==nil end}
local function EntityCategoryFilterDown(cat, units)
    assert(cat==31)
    local found={}
    for _,u in units do if u.gun then table.insert(found,u) end end
    return found
end
""" + gun + """
local data,zone={}, {Allies={{}}}
local function permitted() return allowFirstGun(brain,data,zone) end
tick=239 test(not permitted(),'opening reserved')
tick=240 test(permitted(),'planner may request first gun')
zone.Allies[2]={gun=true}
test(not permitted(),'existing gun or foundation')
zone.Allies[2]=nil
data.PacAre=true test(not permitted(),'protected site') data.PacAre=nil
zone.SHmCr=true test(not permitted(),'shared human base') zone.SHmCr=nil
brain.path=false test(not permitted(),'disconnected') brain.path=true
brain.NemesisAI=false test(not permitted(),'other AI') brain.NemesisAI=true
roster.enemies[2]={} test(not permitted(),'team match') roster.enemies[2]=nil
tick=959 test(permitted(),'before expiry')
tick=960 test(not permitted(),'normal policy restored')

-- Capture the real dispatcher's downstream request, including skipDemand.
local refActionBuildEmergencyPD,refActionBuildAA,refActionBuildSecondPD=33,32,80
local fallback=false
local function EmergencyOnly() return fallback end
local function Opening() end
local function assign(action,tech,bp,extra,skipDemand)
    return {action=action, tech=tech, bp=bp, skip=skipDemand}
end
""" + dispatch + """
local function request(action,water,skip)
    return ConsiderActionToAssign(action,1,10,nil,skip,false,3,data,zone,1,1,1,{}, {},water)
end
test(not request(33,false,false),'expired request uses old filter')
tick=420
local first=request(33,false,false)
test(first and first.action==33 and first.tech==1 and first.bp==10 and first.skip==false,'permit original demand')
test(request(33,false,true).skip,'preserve explicit skip')
test(not request(33,true,false),'naval zone')
test(not request(32,false,false) and not request(80,false,false),'other defenses')

-- The first gun must be requested by the planner in a threatened home zone.
M28Map.subrefLZbCoreBase='ZCore' M28Map.subrefbDangerousEnemiesInThisLZ='HasDangEnemy'
M28UnitInfo.refFactionCybran=3
roster.enemies[2]={} M28Map.iMapSize=256
brain.M28MapCanPathToEnemyWithLand=true
brain.NemesisCloseFront=false
zone.ZCore=true zone.HasDangEnemy=true
tick=239 test(not request(33,false,false),'early economy protected')
tick=240 test(request(33,false,false),'emergency at home')
zone.ZCore=nil test(not request(33,false,false),'no forward fortification') zone.ZCore=true
zone.HasDangEnemy=nil test(not request(33,false,false),'quiet base') zone.HasDangEnemy=true
zone.Allies[2]={gun=true} test(not request(33,false,false),'gun already started') zone.Allies[2]=nil
zone.SHmCr=true test(not request(33,false,false),'shared home') zone.SHmCr=nil
data.PacAre=true test(not request(33,false,false),'pacifist area') data.PacAre=nil
brain.NemesisCloseFront=true test(not request(33,false,false),'close rush') brain.NemesisCloseFront=false
brain.faction=1 test(not request(33,false,false),'other faction') brain.faction=3
brain.path=false brain.M28MapCanPathToEnemyWithLand=false
test(not request(33,false,false),'no land route')
brain.path=true brain.M28MapCanPathToEnemyWithLand=true
for _,field in {'NemesisSeaUntil','NemesisFallback'} do
    brain[field]=true test(not request(33,false,false),field) brain[field]=nil
end
for _,field in {'Human','M28Easy'} do
    brain[field]=true test(request(33,false,false),'stock dispatch for '..field) brain[field]=nil
end
test(not request(33,true,false) and not request(80,false,false),'no naval or second gun')
tick=599 test(request(33,false,false).skip==false,'planner retains demand')
tick=600 test(not request(33,false,false),'outnumbered exception expires')
zone.ZCore=nil zone.HasDangEnemy=nil
roster.enemies[2]=nil brain.NemesisCloseFront=nil M28Map.iMapSize=1024 tick=420
zone.Allies[1].gun=true
test(not request(33,false,false),'existing gun preserves fallback')
fallback=true
test(request(33,false,false).skip,'local emergencies still skip import')
zone.Allies[1].gun=nil fallback=false
roster.enemies[2]={}
test(not request(33,false,false),'no duel policy on team')
brain.NemesisAI=false
test(request(33,false,false).skip==false,'M28 keeps its request')

""")

for layout,ai in (('standalone',root/'lua/AI'),('mixed',root/'hook/mods/m28-variant/lua/AI')):
    factory = (ai/'M28Factory.lua').read_text()
    pair = factory[factory.index('-- A solo land army with room to deploy'):]
    check(layout+' outnumbered land production', """
local refsFactoryNextBlueprintOverride='M28FaOvrd'
local id,upgrade='brl0110',false
local function DetermineWhatToBuild()return id,upgrade end
M28Map.refbCanPathToEnemyBaseWithLand="M28MapCanPathToEnemyWithLand" brain.M28MapCanPathToEnemyWithLand=true
local tanks,guns=3,0
local banned={}
local factory={CanBuild=function(self,bp)return not self[bp] end}
categories.url0103=5
M28UnitInfo.refCategoryMobileDFLand=10
M28UnitInfo.refCategoryLightAttackBot=3
M28UnitInfo.IsUnitRestricted=function(bp,army)assert(army==8) return banned[bp] end
function brain:GetArmyIndex()return 8 end
function brain:GetCurrentUnits(cat)
    if cat==7 then return tanks end
    assert(cat==5)
    return guns
end
""" + pair + """
local function output()return DetermineWhatToBuild(brain,factory) end
tick=200
test(output()==id,'ordinary opening')
brain.NemesisCloseFront=true test(output()==id,'point blank')
brain.NemesisCloseFront=false
test(output()=='url0103','artillery behind escorts')
guns=3 test(output()=='url0107','restore screen')
tanks=2 guns=0 test(output()=='url0107','replace losses')
factory.url0107=true test(output()==id,'no Mantis') factory.url0107=nil
banned.url0107=true test(output()==id,'restricted tank') banned.url0107=nil
tanks=6 banned.url0103=true test(output()=='url0107','restricted artillery') banned.url0103=nil
factory.url0103=true test(output()==id,'no artillery') factory.url0103=nil
factory.M28FaOvrd=true test(output()==id,'explicit order') factory.M28FaOvrd=nil
upgrade=true local a,b=output() test(a==id and b,'upgrade') upgrade=false
for _,v in {'url0105','url0104','ura0102','url0101','url0202'} do
    id=v test(output()==id,'preserve '..v)
end
id='url0107'
for _,k in {'Human','M28Easy','NemesisSeaUntil','NemesisFallback','M28IsDefeated'} do
    brain[k]=true test(output()==id,k) brain[k]=nil
end
brain.M28MapCanPathToEnemyWithLand=false test(output()==id,'disconnected') brain.M28MapCanPathToEnemyWithLand=true
roster.friends[2]=enemy test(output()==id,'shared team') roster.friends[2]=nil
tick=179 test(output()==id,'too soon')
tick=180 test(output()=='url0103','normal production window')
tick=780 test(output()==id,'release to stock planner')

id='url0101' factory.UnitId='urb0101'
categories.url0101=11 categories.url0105=12 categories.url0208=13 categories.url0107=14
local count={[11]=10,[12]=5,[13]=2,[14]=14}
function brain:GetCurrentUnits(cat)return count[cat] end
tick=539 test(output()==id,'opening scouts')
tick=540
for k,v in {[11]=9,[12]=6,[13]=3,[14]=13} do
    local old=count[k] count[k]=v test(output()==id,'preserve scout without surplus') count[k]=old
end
factory.M28FaOvrd=true test(output()==id,'explicit scout') factory.M28FaOvrd=nil
factory.url0105=true test(output()==id,'no engineer') factory.url0105=nil
banned.url0105=true test(output()==id,'restricted engineer') banned.url0105=nil
brain.Human=true test(output()==id,'player retains scout') brain.Human=nil
test(output()=='url0105','rebuild depleted crew')
tick=554
local other={UnitId='urb0101',CanBuild=factory.CanBuild}
test(DetermineWhatToBuild(brain,other)==id,'shared cooldown')
tick=555 test(output()=='url0105','one more engineer')
tick=900 test(output()==id,'resume scout queue')
""")
    team = (ai/'M28Team.lua').read_text()
    start = team.index('    local function facingTeam(')
    opening = team[start:team.index('\nend\n',start)]
    start = factory.index('    local produce = GetBlueprintToBuildForLandFactory')
    early = factory[start:factory.index('    local online = import(',start)]
    check(layout+' outnumbered opening', """
local subreftoFriendlyHumanAndAIBrains,subreftoEnemyBrains='M28TeamFriendlyBrains','M28TeamEnemyBrains'
local tTeamData={roster}
local refiTotalBuildCount='M28FacTotBC'
local f={UnitId='land'}
local native,waited,invocations=0,0,0
local function GetBlueprintToBuildForLandFactory(b,u)
    assert(b==brain and u==f)
    native=native+1
    return 'planned',true
end
local function GetBlueprintThatCanBuildOfCategory(b,c,u)
    assert(b==brain and u==f)
    return 'early bot'
end
local function EntityCategoryContains(c,id) return id=='land' end
local function ConsiderSpecialStrategyAssignment(i) invocations=invocations+1 end
local function WaitTicks(n) waited=n end
local function IsAlly(a,b) return not brain.ffa and (a==2 and b>=3 or a==3 and b==4 and not brain.split) end
M28UnitInfo.refCategoryMobileDFLand=5
M28UnitInfo.refCategoryMobileBomb=1
M28UnitInfo.IsUnitRestricted=function() return false end
M28Overseer.refbFirstBomber='M28FirstB'
M28Overseer.refbPrioritiseLand='M28PrioritiseLand'
M28Overseer.refbPrioritiseLowTech='M28PrioritiseLowTech'
categories.ENGINEER=1
categories.ARTILLERY=1
function brain:GetArmyIndex()return 1 end
function brain:IsDefeated()return false end
function brain:GetCurrentUnits(c) return c==M28UnitInfo.refCategoryEngineer and 3 or 0 end
brain.M28MapCanPathToEnemyWithLand=true
M28UnitInfo.refFactionAeon=2
local faction,water=1,0
function brain:GetFactionIndex() return faction end
function brain:GetMapWaterRatio() return water end
local function rival(i) return {GetArmyIndex=function() return i end} end
tick=108
""" + opening + """
""" + early + """
local function classify(n,span,depth,distance)
    roster.enemies={}
    for i=1,n do roster.enemies[i]=rival(i+1) end
    roster.M28TeamFriendlyBrains=roster.friends
    roster.M28TeamEnemyBrains=roster.enemies
    brain.NemesisCloseFront,brain.NemesisExpansionQueue,brain.NemesisOpeningEscort=nil,nil,nil
    brain.NemesisOutnumbered=nil
    brain.M28ODistToNearestEnemyBase=distance
    M28Map.rMapPlayableArea={10,12,span+10,depth+12}
    local before=invocations
    waited=0
    ConsiderSpecialStrategyAssignment(1)
    test(before+1==invocations,'original strategy runs once')
    test(not brain.M28PrioritiseLand and not brain.M28PrioritiseLowTech,'temporary priorities released')
end
local function standard(label)
    local n=native
    local id,upgrade=GetBlueprintToBuildForLandFactory(brain,f)
    test(id=='planned' and upgrade and native==n+1,label)
end
for _,n in {3,4} do
    f[refiTotalBuildCount]=n
    classify(1,512,512,300)
    standard('duel')
    for _,rivals in {2,3} do
        classify(rivals,512,512,320)
        test(brain.NemesisOutnumbered and brain.NemesisExpansionQueue and waited==1500,'room for expansion')
        if rivals==3 and n==3 then
            test(GetBlueprintToBuildForLandFactory(brain,f)=='early bot','one 1v3 escort')
        else
            standard('native engineer, scout or combat orders')
        end
        local boundary=rivals==3 and 300 or 180
        classify(rivals,512,512,boundary)
        test(brain.NemesisExpansionQueue,'distance threshold')
        classify(rivals,512,512,boundary-1)
        test(not brain.NemesisExpansionQueue,'insufficient approach distance')
        if rivals==3 then
            test(GetBlueprintToBuildForLandFactory(brain,f)=='early bot','overlapping rushes keep both escorts')
        end
        classify(rivals,512,512,160)
        test(not brain.NemesisExpansionQueue and waited==1500,'close start')
        standard('existing close-front response')
        classify(rivals,1024,1024,179)
        test(not brain.NemesisExpansionQueue and waited==0,'large map with close spawns')
        test(GetBlueprintToBuildForLandFactory(brain,f)=='early bot','close spawn keeps screen')
        classify(rivals,1024,1024,nil)
        test(not brain.NemesisExpansionQueue,'unknown distance')
        classify(rivals,1024,1024,600)
        test(brain.NemesisExpansionQueue and waited==0,'distant spawns')
        if rivals==3 and n==3 then
            test(GetBlueprintToBuildForLandFactory(brain,f)=='early bot','one 1v3 escort')
        else
            standard('open front')
        end
        classify(rivals,256,256,210)
        test(brain.NemesisOutnumbered and not brain.NemesisExpansionQueue and waited==1500,'tight front')
        test(GetBlueprintToBuildForLandFactory(brain,f)=='early bot','early screen retained')
    end
    faction,water=2,0.60
    classify(3,1024,1024,450)
    test(not brain.NemesisExpansionQueue and GetBlueprintToBuildForLandFactory(brain,f)=='early bot','Aeon coastal 1v3')
    classify(2,1024,1024,450)
    standard('Aeon coastal 1v2')
    water=0.50
    classify(3,1024,1024,450)
    test(brain.NemesisExpansionQueue,'Aeon land threshold')
    faction,water=3,0.60
    classify(3,1024,1024,450)
    test(brain.NemesisExpansionQueue,'other coastal factions')
    faction,water=1,0
    classify(2,256,512,300)
    test(not brain.NemesisExpansionQueue and waited==1500,'narrow strip')
    classify(4,512,512,300)
    test(not brain.NemesisExpansionQueue,'larger fight')
    brain.ffa=true
    classify(2,512,512,300)
    test(not brain.NemesisExpansionQueue,'separate teams')
    brain.ffa=nil
    brain.split=true
    classify(3,512,512,300)
    test(not brain.NemesisExpansionQueue,'third opponent has a different team')
    brain.split=nil
    for _,field in {'Human','M28Easy'} do
        brain[field]=true
        classify(2,512,512,300)
        test(not brain.NemesisExpansionQueue,field)
        standard('human or easy')
        brain[field]=nil
    end
    roster.friends[3]={Human=true}
    classify(2,512,512,300)
    test(not brain.NemesisExpansionQueue,'sparse teammate')
    standard('mixed team')
    roster.friends[3]=nil
    brain.NemesisAI=false
    classify(2,512,512,300)
    test(not brain.NemesisExpansionQueue,'other AI')
    standard('other AI')
    brain.NemesisAI=true
end
""")
    start = factory.index('    local function duelOpeningScreen(')
    screen = factory[start:factory.index('    GetBlueprintToBuildForLandFactory = function(',start)]
    wrapper = factory[start+len(screen):factory.index('    -- Use the first air line',start)]
    check(layout+' early armor', """
local M28Orders={bDontConsiderCombinedArmy=true}
local refsFactoryNextBlueprintOverride='M28FaOvrd'
local refiTotalBuildCount='M28FacTotBC'
local M28Utilities={}
local t1Engineers,builders,armor,mobileGuns=1,2,3,5
local contains=EntityCategoryContains
local function EntityCategoryContains(category,id)
    return category==armor and id=='tank' or category==categories.TECH1 and (id=='uab0101' or id=='xsb0101' or id=='urb0101') or contains(category,id)
end
M28UnitInfo.refCategoryMex=4
M28Team.subrefbTeamIsStallingMass='M28TeamStallingMass'
M28Team.subrefbTeamIsStallingEnergy='M28TeamStallingEnergy'
local units={[2]=6,[3]=0,[4]=4}
local bank={MASS=80,ENERGY=600}
local reclaimed=0
brain.GetArmyStat=function(self,name) assert(name=='Economy_Reclaimed_Mass') return {Value=reclaimed} end
brain.GetCurrentUnits=function(self,cat) return units[cat] end
brain.GetEconomyStored=function(self,key) return bank[key] end
brain.GetArmyIndex=function() return 1 end
local restricted=false
M28UnitInfo.IsUnitRestricted=function() return restricted end
local f={UnitId='worker', M28FacTotBC=6, id=11,
    GetHealth=function() return 100 end, GetMaxHealth=function() return 100 end,
    GetAIBrain=function() return brain end, GetEntityId=function(self) return self.id end,
    CanBuild=function(self,id) return id=='tank' end}
local function GetBlueprintThatCanBuildOfCategory(b,cat,fac) assert(cat==armor and fac==f) return 'tank' end
local __blueprints={tank={Economy={BuildCostMass=70,BuildCostEnergy=450}}}
""" + screen + """
local function choose() return duelOpeningScreen(brain,f,'worker',false) end
tick=119 test(not choose(),'too soon')
tick=120
test(not duelOpeningScreen(brain,f,'scout',false),'preserve scout')
test(not duelOpeningScreen(brain,f,'worker',true),'preserve upgrade')
f.M28FaOvrd=true test(not choose(),'explicit order') f.M28FaOvrd=nil
units[2]=5 test(not choose(),'worker floor') units[2]=6
units[4]=3 test(not choose(),'income floor') units[4]=4
units[3]=2 test(not choose(),'sufficient armor') units[3]=0
bank.MASS=65 test(not choose(),'mass') bank.MASS=80
bank.ENERGY=500 test(not choose(),'energy buffer') bank.ENERGY=600
restricted=true test(not choose(),'unit restrictions') restricted=false
roster.M28TeamStallingMass=true test(not choose(),'stall') roster.M28TeamStallingMass=nil
M28Orders.bDontConsiderCombinedArmy=false test(not choose(),'manual') M28Orders.bDontConsiderCombinedArmy=true
roster.enemies[3]={} test(not choose(),'multiple enemies') roster.enemies[3]=nil
test(not brain.NemesisDuelOpeningScreen,'no reservation on rejected orders')
reclaimed=200 test(not choose() and not brain.NemesisDuelOpeningScreen,'retain productive reclaim queue')
reclaimed=199 test(choose()=='tank','first slot')
f.id=12 test(not choose(),'one producer') f.id=11
f.M28FacTotBC=7 test(choose()=='tank','second slot')
f.M28FacTotBC=8 test(not choose(),'no repeat after losses')
brain.NemesisDuelOpeningScreen=nil
tick=210 test(not choose(),'window closed')
local request,upgrade='worker',false
local function lineOrder() return request,upgrade end
local function firstHoplites() return false end
local function replaceWorker() return nil end
""" + wrapper + """
local function dispatch() return GetBlueprintToBuildForLandFactory(brain,f) end
tick=160
request='scout' test(dispatch()=='scout','preserve native scout')
request='worker' upgrade=true
local bp,up=dispatch()
test(bp=='worker' and up,'preserve native upgrade')
upgrade=false f.M28FaOvrd=true
test(dispatch()=='worker','override survives wrapper')
f.M28FaOvrd=nil
bp,up=dispatch()
test(bp=='tank' and up==false,'escort returned by live dispatcher')
f.M28FacTotBC=f.M28FacTotBC+2
test(dispatch()=='worker','normal production resumes')

local pick,build='artillery',true
GetBlueprintThatCanBuildOfCategory=function(owner,cat,fac)
    assert(owner==brain and cat==mobileGuns and fac==f)
    return pick
end
f.CanBuild=function(self,id)return build and id=='artillery' end
f.UnitId='uab0101'
units[armor],units[mobileGuns]=4,0
request='tank'
local function order(expected,msg)
    local id,up=dispatch()
    test(id==expected and not up,msg)
end
tick=179 order('tank','preserve early tanks')
tick=180 order('artillery','start filling battery')
units[armor]=3 order('tank','minimum screen')
units[armor]=5 units[mobileGuns]=2 order('tank','one gun per two tanks')
units[armor]=6 order('artillery','new pair adds a gun slot')
units[armor]=40 units[mobileGuns]=14 order('tank','cap')
units[mobileGuns]=0
for _,key in {'NemesisPass','NemesisLastLine','NemesisReturnLine','NemesisSeaUntil','NemesisFallback','Human','M28Easy'} do
    brain[key]={start=0} test(not duelProduction(brain,f,'tank',false),key) brain[key]=nil
end
roster.enemies[2]={} order('tank','no 1v2 substitution') roster.enemies[2]=nil
roster.friends[2]={} order('tank','no shared army') roster.friends[2]=nil
M28Overseer.bNoRushActive=true order('tank','no rush') M28Overseer.bNoRushActive=nil
M28Orders.bDontConsiderCombinedArmy=false order('tank','inactive factory') M28Orders.bDontConsiderCombinedArmy=true
brain.NemesisAI=false order('tank','stock M28') brain.NemesisAI=true
brain.path=false order('tank','disconnected land') brain.path=true
f.M28FaOvrd=true order('tank','explicit override') f.M28FaOvrd=nil
f.GetHealth=function()return 87 end order('tank','damaged factory')
f.GetHealth=function()return 88 end order('artillery','repaired')
for _,id in {'ueb0101','uab0201','xsb0301','urb0201','custom'} do
    f.UnitId=id order('tank','keep '..id..' production')
end
f.UnitId='urb0101' order('artillery','Cybran battery')
f.UnitId='xsb0101' order('artillery','Seraphim battery')
f.UnitId='uab0101'
local owner=f.GetAIBrain f.GetAIBrain=function()return {} end order('tank','foreign factory') f.GetAIBrain=owner
build=false order('tank','cannot build') build=true
restricted=true order('tank','restricted') restricted=false
pick=nil order('tank','no artillery blueprint') pick='artillery'
tick=320
for _,id in {'worker','scout','aa','support'} do request=id order(id,'preserve '..id) end
request='tank' upgrade=true
bp,up=dispatch() test(bp=='tank' and up,'preserve upgrade') upgrade=false
tick=779 order('artillery','last eligible second')
tick=780 order('tank','window closes')

-- Share surplus Mole orders, leaving the regular battery cap intact.
f.UnitId='urb0101'
f.CanBuild=function(self,id) return build and (id=='url0103' or id=='url0105') end
categories.url0101=6
request='url0101'
units[builders]=32
f.M28FacTotBC=20
units[6],units[armor],units[mobileGuns]=8,4,14
local home={0,0,0}
local acu={IsUnitState=function(self,tag) return tag=='Upgrading' and self.upgrading end,
    GetAIBrain=function() return brain end,GetPosition=function() return {90,0,0} end}
M28Utilities.GetDistanceBetweenPositions=function(a,b) return b[1]-a[1] end
M28Map.GetPlayerStartPosition=function() return home end
M28UnitInfo.IsUnitValid=function(u) return u and not u.Dead end
brain.GetListOfUnits=function() return {acu} end
local function opening(span)
    brain.M28ODistToNearestEnemyBase=span
    brain.NemesisSupportOpening=nil
end
opening(465)
acu.upgrading=true
tick=299 order(request,'preserve early scouts')
tick=420 order(request,'late factory cannot start policy')
tick=300
acu.upgrading=false order(request,'no commander upgrade')
acu.upgrading=true
acu.Dead=true order(request,'lost commander') acu.Dead=nil
acu.GetPosition=function() return {155,0,0} end
order(request,'commander leading push')
acu.GetPosition=function() return {90,0,0} end
home=nil order(request,'unknown home') home={0,0,0}
f.M28FaOvrd=true order(request,'explicit scout') f.M28FaOvrd=nil
test(not brain.NemesisSupportOpening,'no activation from rejected orders')
units[4],units[builders]=12,19
order(request,'worker floor before activation')
units[builders]=20
order('url0105','construction reserve ready')
opening(465)
units[4],units[builders]=18,21
order(request,'expansion lacks spare builders')
test(not brain.NemesisSupportOpening,'worker shortage cannot activate')
units[builders]=22
order('url0105','commander upgrading near home')
units[4],units[builders]=4,32
acu.upgrading=false
tick=420 order('url0103','cover after upgrade')
tick=419 acu.upgrading=true
opening(465) order('url0103','last activation second')
units[builders]=31
order('url0105','worker below reserve')
order('url0105','recheck same factory slot')
restricted=true order(request,'restricted worker') restricted=false
f.M28FacTotBC=21 order('url0103','odd slot keeps artillery')
f.M28FacTotBC=22 order('url0105','next even slot')
units[builders]=32 order('url0103','worker reserve met')
units[6]=7 order(request,'replace lost scout') units[6]=8
units[armor]=3 order(request,'no tank cover') units[armor]=4
opening(nil) order(request,'unknown travel distance')
opening(319) order(request,'short rush')
opening(320) order('url0103','medium front')
opening(600) order(request,'long front')
opening(599) order('url0103','upper edge')
for _,key in {'NemesisPass','NemesisLastLine','NemesisReturnLine','NemesisFallback','Human'} do
    brain[key]={start=0} order(request,key) brain[key]=nil
end
roster.enemies[2]={} order(request,'outnumbered') roster.enemies[2]=nil
brain.path=false order(request,'island') brain.path=true
brain.NemesisAI=false order(request,'other AI') brain.NemesisAI=true
f.UnitId='uab0101' order(request,'other factory') f.UnitId='urb0101'
f.M28FaOvrd=true order(request,'explicit scout') f.M28FaOvrd=nil
upgrade=true bp,up=dispatch() test(bp==request and up,'preserve upgrade') upgrade=false
build=false order(request,'unavailable Medusa') build=true
restricted=true order(request,'restricted Medusa') restricted=false
tick=899 order('url0103','final surplus slot')
tick=900 order(request,'resume normal scouts')


""")

for layout,ai in (('standalone',root/'lua/AI'),('mixed',root/'hook/mods/m28-variant/lua/AI')):
    commander = (ai/'M28ACU.lua').read_text()
    start = commander.index('    local function engineerRole(')
    transition = commander[start:commander.index('    -- Check the actual slot.',start)]
    check(layout+' commander handoff', """
local refbDoingInitialBuildOrder='M28ACUInitialBO'
local M28Economy={refiOurHighestFactoryTechLevel='M28EOurHighestFactoryTech'}
M28Team.subrefiHighestEnemyGroundTech='M28TeamHighestEnemyGround'
local army, industry = 10, 2
categories.TECH2=4
M28UnitInfo.refCategoryT2Mex=1
M28UnitInfo.refCategoryT3Mex=2
local count={[10]=12,[8]=2,[3]=4}
brain.GetCurrentUnits=function(self,category) return count[category] end
brain.M28EOurHighestFactoryTech=2
roster.M28TeamHighestEnemyGround=2
local M28Utilities={GetDistanceBetweenPositions=function(a,b) return math.abs(a[1]-b[1]) end}
function M28Map.GetPlayerStartPosition(b) return {100,0,0} end
function M28UnitInfo.GetUnitHealthPercent(u) return u.health end
local allied=true
function IsAlly(a,b) return allied and a==2 and b==3 end
local releases=0
local function releaseDuel(acu,order,now)
    assert(acu.NemesisEngineering and acu.NemesisDuel==order and now>0)
    releases=releases+1
end
""" + transition + """
local function early() return engineerRole(brain,{},720) end
local acu={NemesisDuel={}}
test(not engineerRole(brain,acu,720) and releases==0 and not acu.NemesisEngineering,'T2 field role retained')
test(acu.NemesisRoleCheck==728 and not engineerRole(brain,acu,727),'normal review cadence')
test(not engineerRole(brain,{},1079),'before deadline')
test(engineerRole(brain,acu,1080) and acu.NemesisEngineering and releases==1,'normal T2 eligibility restored')
test(engineerRole(brain,acu,1090) and releases==1,'handoff released once')
count[10]=11 test(not engineerRole(brain,{},1100),'insufficient army') count[10]=12
count[8]=1 test(not engineerRole(brain,{},1100),'insufficient industry') count[8]=2
count[3]=3 test(not engineerRole(brain,{},1100),'insufficient income') count[3]=4
brain.M28EOurHighestFactoryTech=1 test(not early(),'T1 opening')
brain.M28EOurHighestFactoryTech=3 test(early(),'own T3 safety')
test(not engineerRole(brain,{M28ACUInitialBO=true},850),'preserve initial order')
brain.M28EOurHighestFactoryTech=2
roster.M28TeamHighestEnemyGround=3 test(early(),'known T3 threat') roster.M28TeamHighestEnemyGround=2
roster.enemies[2]={} test(early(),'multiple opponents') roster.enemies[2]=nil
roster.friends[2]={} test(early(),'teammate') roster.friends[2]=nil
brain.path=false test(early(),'islands') brain.path=true
brain.NemesisFallback=true test(early(),'fallback') brain.NemesisFallback=nil
brain.NemesisPersonality='other' test(early(),'specialist') brain.NemesisPersonality='nemesisai'
brain.NemesisAI=nil test(early(),'inactive policy')
brain.NemesisAI=true
brain.NemesisCloseFront=false
roster.M28TeamEnemyBrains=roster.enemies
brain.M28ODistToNearestEnemyBase=625
tick=620
roster.M28TeamHighestEnemyGround=3
function enemy:GetArmyIndex()return 2 end
local second={GetArmyIndex=function()return 3 end}
local function hold(distance,hp,now)
    local unit={health=hp,GetPosition=function()return {100+distance,0,0} end}
    return not engineerRole(brain,unit,now or tick)
end
test(not hold(100,1),'a stale paired marker does not change duels')
roster.enemies[2]=second
test(hold(86,0.8),'healthy deployed commander stays in field')
second.M28IsDefeated=true test(not hold(120,1),'second opponent defeated') second.M28IsDefeated=nil
enemy.M28IsDefeated=true test(not hold(120,1),'first opponent defeated') enemy.M28IsDefeated=nil
test(not hold(85,1),'near base')
test(not hold(100,0.79),'injured commander')
test(hold(120,1,899) and not hold(120,1,900),'bounded deployment')
allied=false test(not hold(100,1),'FFA') allied=true
brain.M28EOurHighestFactoryTech=3 test(not hold(100,1),'own T3') brain.M28EOurHighestFactoryTech=2
brain.Human=true test(not hold(120,1),'human commander') brain.Human=nil
brain.path=false test(not hold(120,1),'disconnected') brain.path=true
brain.M28ODistToNearestEnemyBase=140 test(not hold(120,1),'short route')
brain.M28ODistToNearestEnemyBase=625
brain.NemesisFallback=true test(not hold(120,1),'recovery')
brain.NemesisFallback=nil
roster.friends[2]={} test(not hold(120,1),'teammate')

""")


for layout,ai in (('standalone',root/'lua/AI'),('mixed',root/'hook/mods/m28-variant/lua/AI')):
    commander = (ai/'M28ACU.lua').read_text()
    at = commander.index('    local distantGuns =')
    policy = commander[at:commander.index('    local snipe = IsTargetSuitableSnipeTarget',at)]
    at = commander.index('    local function seen(unit, army)')
    visibility = commander[at:commander.index('    local function anchor(',at)]
    retry = commander[commander.index('    local function holdCancelledTech3('):commander.index('    -- Check the actual slot.')]
    check(layout+' distant gun economy', r"""
local M28Orders={bDontConsiderCombinedArmy=true,NemesisHoldTech3=function() return brain.holdT3 end}
local M28Utilities={GetDistanceBetweenPositions=function(a,b)
    return math.abs(a[1]-b[1])
end}
local function distance(a,b) return M28Utilities.GetDistanceBetweenPositions(a,b) end
categories.COMMAND=64
M28UnitInfo.refCategoryLandCombat=2
M28UnitInfo.refCategoryIndirect=4
M28UnitInfo.refCategoryPD=8
M28UnitInfo.IsUnitValid=function(u) return u and not u.Dead end
M28Map.reftClosestEnemyBase='ClosestEB'
local state={ClosestEB={680,0,0}}
local zone={}
brain.M28ODistToNearestEnemyBase=680
brain.GetArmyIndex=function() return 1 end
local contacts={}
local queries=0
function brain:GetUnitsAroundPoint(category,pos,radius,alliance)
    assert(category==(2+4+8)*categories.LAND+64 and radius==170 and alliance=='Enemy')
    assert(pos==acu.pos)
    queries=queries+1
    return contacts
end
function M28Map.GetLandOrWaterZoneData(pos,byPosition,team)
    assert(pos==acu.pos and byPosition and team==1)
    return zone,state
end
acu={UnitId='uel0001',pos={0,0,0}}
function acu:GetAIBrain() return brain end
function acu:GetPosition() return self.pos end
local function EntityCategoryContains(category,id) return category==64 and id=='commander' end
local candidate,cheap='HeavyAntiMatterCannon',false
local calls=0
function GetACUUpgradeWanted(u,tele,data,team,plateau,ignoreEco)
    assert(u==acu and tele==false and data==zone and (team==state or team==nil)
        and plateau==1 and ignoreEco==false,'preserve native arguments')
    calls=calls+1
    return candidate,cheap
end
""" + visibility + retry + policy + r"""
local function choose(withoutState)
    local before=calls
    local context=state
    if withoutState then context=nil end
    local id,ignore=GetACUUpgradeWanted(acu,false,zone,context,1,false)
    assert(calls==before+1,'native decision runs exactly once')
    return id,ignore
end
local function deferred()
    local id,ignore=choose()
    return id==nil and ignore==false
end
local function native()
    local id,ignore=choose()
    return id==candidate and ignore==cheap
end
local function enemy(id,gap,mass)
    local u={UnitId=id,pos={gap,0,0},mass=mass or 1}
    function u:GetPosition() return self.pos end
    function u:GetBlueprint() return {Economy={BuildCostMass=self.mass}} end
    function u:GetBlip(army)
        assert(army==1)
        if self.noBlip then return end
        return {IsSeenNow=function(_,index) assert(index==1) return not u.hidden end,
            IsKnownFake=function(_,index) assert(index==1) return u.fake end}
    end
    return u
end
test(deferred(),'Painted Desert distant gun deferred')
test(choose(true)==nil,'resolve missing zone context')
test(not brain.NemesisEngineering,'no role change')
for _,spec in {{'uel0001','HeavyAntiMatterCannon'},{'ual0001','CrysalisBeam'},
        {'ual0001','HeatSink'},{'ual0001','FAF_CrysalisBeamAdvanced'},
        {'url0001','CoolingUpgrade'},{'xsl0001','RateOfFire'}} do
    acu.UnitId,candidate=spec[1],spec[2]
    test(deferred(),'regular gun '..candidate)
end
acu.UnitId='uel0001' candidate='HeavyAntiMatterCannon'
for _,id in {'AdvancedEngineering','T3Engineering','LeftPod','RightPod','Shield',
        'ShieldHeavy','DamageStabilization','StealthGenerator','ResourceAllocation','Teleporter'} do
    candidate=id test(native(),'native non-gun '..id)
end
candidate='T3Engineering' brain.holdT3=true
test(deferred(),'existing T3 hold survives') brain.holdT3=nil
candidate=nil test(deferred(),'native economy refusal survives')
candidate='HeavyAntiMatterCannon' cheap=true
test(native(),'native cheap upgrade exception survives') cheap=false
acu.NemesisEngineering=true local before=calls
local id,ignore=GetACUUpgradeWanted(acu,false,zone,state,1,false)
test(id==nil and ignore==false and calls==before,'engineering keeps its controller')
acu.NemesisEngineering=nil
brain.M28ODistToNearestEnemyBase=599 test(native(),'short duel unchanged')
brain.M28ODistToNearestEnemyBase=600 test(deferred(),'long duel threshold')
brain.M28ODistToNearestEnemyBase=nil test(native(),'unknown start distance')
brain.M28ODistToNearestEnemyBase=680
acu.pos={455,0,0} test(native(),'near enemy base')
acu.pos={454,0,0} test(deferred(),'outside enemy base approach') acu.pos={0,0,0}
state.ClosestEB=nil test(native(),'unknown enemy base') state.ClosestEB={680,0,0}
local commander=enemy('commander',170)
contacts={commander} test(native(),'approaching confirmed commander')
commander.pos={171,0,0} test(deferred(),'distant commander') commander.pos={170,0,0}
for _,flag in {'hidden','fake','Dead','noBlip'} do
    commander[flag]=true test(deferred(),'ignore '..flag..' commander') commander[flag]=nil
end
local tank=enemy('tank',120,449)
contacts={tank} test(deferred(),'small raiding force is not a gun budget')
tank.mass=450 test(native(),'substantial confirmed force')
tank.pos={121,0,0} test(deferred(),'distant force') tank.pos={120,0,0}
for _,flag in {'hidden','fake','Dead','noBlip'} do
    tank[flag]=true test(deferred(),'ignore '..flag..' force') tank[flag]=nil
end
contacts={enemy('tank',115,150),enemy('tank',120,150),enemy('tank',119,150)}
test(native(),'aggregate local ground threat')
contacts={} test(deferred(),'gun budget returns when contact clears')
local before=queries
for _,flag in {'Human','M28Easy','NemesisFallback','NemesisSeaUntil','M28IsDefeated','NemesisRetired'} do
    brain[flag]=true test(native(),'isolation '..flag) brain[flag]=nil
end
brain.NemesisAI=false test(native(),'M28 unchanged') brain.NemesisAI=true
brain.NemesisPersonality='nemesisaiturtle' test(native(),'specialist unchanged') brain.NemesisPersonality='nemesisai'
brain.path=false test(native(),'disconnected unchanged') brain.path=true
for _,flag in {'bNoRushActive','bPacifistModeActive'} do
    M28Overseer[flag]=true test(native(),flag) M28Overseer[flag]=nil
end
M28Map.bIsCampaignMap=true test(native(),'campaign unchanged') M28Map.bIsCampaignMap=nil
roster.friends[2]={Human=true} test(native(),'human teammate') roster.friends[2]=nil
roster.enemies[4]={} test(native(),'multiple enemies') roster.enemies[4]=nil
roster.active[2]={NemesisAI=false} test(native(),'shared M28 control') roster.active[2]=nil
M28Orders.bDontConsiderCombinedArmy=false test(native(),'uncontrolled ACU')
test(queries==before,'excluded owners do not query threats')
acu.M28Active=true test(deferred(),'explicit AI control may economize')
M28Orders.bDontConsiderCombinedArmy=true acu.M28Active=nil
acu.UnitId='modded_commander' test(native(),'unrecognized hull unchanged') acu.UnitId='uel0001'
-- The policy chooses upgrades only. It must not touch retreat or orders.
acu.NemesisWithdrawUntil=999 acu.NemesisBreakUntil=999 acu.NemesisEvacuation=true
test(deferred() and acu.NemesisWithdrawUntil==999 and acu.NemesisBreakUntil==999
    and acu.NemesisEvacuation==true,'retreat ownership preserved')
test(native()==false and not brain.NemesisEngineering,'deferred request does not retire commander')
""")



# Exercise exactly the resource policy emitted into both runtime layouts.
for prefix, ai in (('standalone',root/'lua/AI'),('mixed',root/'hook/mods/m28-variant/lua/AI')):
    land = (ai/'M28Land.lua').read_text()
    planner = land[land.index('    local function ResourceRaidDuel('):land.index('    local function PlanApproach(')]
    split = land[land.index('    local function SplitWing('):land.index('    local function KeepWing(')]
    keep = land[land.index('    local function KeepWing('):land.index('    -- Give a few local tanks short firing opportunities')]
    fixture = r"""
local Strategy={LandDuel=LandDuel}
local LandOwner=LandOwner
brain.M28ODistToNearestEnemyBase=1000
tick=300
local refiRaidingTargetZone='M28LRdTr'
local refoAssignedUnitToGuard='M28LAMAAToG'
M28UnitInfo.refCategoryMobileDFLand=100
M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam='M28UnitPlateauAndZone'
M28UnitInfo.refiTimeLastTriedRetreating='M28UnitTimeLstRetr'
M28UnitInfo.refbUnitStuckAlternating='M28UnitStckAlt'
M28UnitInfo.IsUnitValid=function(u) return u and not u.Dead end
for _,name in {'EXPERIMENTAL','ENGINEER','COMMAND','SUBCOMMANDER','ARTILLERY'} do categories[name]=1 end
local screen=80
M28Orders={bDontConsiderCombinedArmy=true,reftiLastOrders='M28OrdersLastOrders',subrefiOrderType=1,
    subreftOrderPosition=2,subrefoOrderUnitTarget=3,refiOrderIssueMove=1,refiOrderIssueAggressiveMove=4}
local function move(u,p,kind,append)
    local order={kind,p}
    if append then table.insert(u.M28OrdersLastOrders,order) else u.M28OrdersLastOrders={order} end
end
M28Orders.IssueTrackedMove=function(u,p,_,append) move(u,p,1,append) end
M28Orders.IssueTrackedAggressiveMove=function(u,p,_,append) move(u,p,4,append) end
local function Ready(u,now)
    return not u.Dead and not u.M28LAMAAToG and not u.M28LRdTr and not u.M28UnitStckAlt and not u.M28UnitSpecialMicroActive
        and not (u.M28OrdersLastOrders and u.M28OrdersLastOrders[2]) and u:GetHealth() >= 70
end
local function CanAdvanceFromZone() return true end
local assignments='M28UnitPlateauAndZone'
local function tank(i)
    return {UnitId='tank',M28UnitPlateauAndZone={{1,1}},pos={0,0,i*0.2},
        GetAIBrain=function() return brain end,GetEntityId=function() return i end,
        GetPosition=function(self) return self.pos end,GetHealth=function(self) return self.health or 100 end,
        GetMaxHealth=function() return 100 end,GetFractionComplete=function() return 1 end,
        IsUnitState=function(self,kind) return kind=='Moving' and not self.stopped or kind=='Attached' and self.attached end,
        IsIdleState=function(self) return self.stopped end,
        GetBlueprint=function() return {Physics={MaxSpeed=2}} end}
end
EntityCategoryContains=function(category,id) return id=='tank' end
M28Map.refPathingTypeLand='Land'
M28Map.subrefPlateauLandZones='M28PlateauLandZones'
M28Map.subrefLZTeamData='Subteam'
-- Mirror the production reference keys used by the lean build.
M28Map.subrefbPacifistArea='PacAre'
M28Map.subrefbDangerousEnemiesInThisLZ='HasDangEnemy'
M28Map.subrefbDangerousEnemiesInAdjacentWZ='WZNearEnemies'
M28Map.subrefThreatEnemyDFStructures='ESDFTo'
M28Map.subrefiNearbyEnemyLongRangeDFThreat='NrEnLRT'
M28Map.refiEnemyAirToGroundThreat='EnA2GT'
M28Map.subrefTThreatEnemyCombatTotal='ECTotal'
M28Map.subrefLZThreatAllyMobileDFTotal='ATDFT'
M28Map.subrefThreatEnemyStructureTotalMass='ESTM'
M28Map.subrefLZDFThreatWanted='DFWanted'
M28Map.refiModDistancePercent='ModDPC'
M28Map.subrefbLZWantsDFSupport='LZWantsDFSupport'
M28Map.reftClosestEnemyBase='ClosestEB'
M28Map.subrefLZbCoreBase='ZCore'
local state={ClosestEB={1000,0,0},ModDPC=0.2}
M28Map.tAllPlateaus={{M28PlateauLandZones={{Subteam={state}}}}}
M28Map.tMassPoints={{400,0,150},{450,0,-160}}
M28Map.GetPlateauAndLandZoneReferenceFromPosition=function() return 1,1 end
local function distance(a,b)
    local x,z=a[1]-b[1],a[3]-b[3]
    return math.sqrt(x*x+z*z)
end
M28Utilities={GetDistanceBetweenPositions=distance}
local function GetTerrainHeight() return 0 end
local blocked,nuke,water,detour,collapse=false,false,false,false,false
local calls=0
M28Conditions.IsLocationInPlayableArea=function(p) return not blocked and math.abs(p[1])<2000 and math.abs(p[3])<2000 end
M28Conditions.IsTargetNearActiveNukeTarget=function() return nuke end
local NavUtils={GetLabel=function(layer,p) return water and 2 or 1 end}
NavUtils.PathTo=function(layer,a,b)
    calls=calls+1
    if blocked then return end
    if detour then return {a,b},2,900 end
    if collapse and math.abs(a[3])>40 then return {a,{250,0,0},b},3,distance(a,b)+200 end
    return {a,b},2,distance(a,b)
end
"""
    check(prefix+' resource raid route and scope', fixture+planner+r"""
local start,goal={0,0,0},{1000,0,0}
test(ResourceRaidDuel(brain),'large connected normal duel')
test(not ResourceRaidDuel(nil),'missing owner')
M28Map.iMapSize=512 test(not ResourceRaidDuel(brain),'small map') M28Map.iMapSize=1024
brain.M28ODistToNearestEnemyBase=739 test(not ResourceRaidDuel(brain),'short land duel') brain.M28ODistToNearestEnemyBase=1000
brain.Human=true test(not ResourceRaidDuel(brain),'human control') brain.Human=nil
brain.NemesisPersonality='nemesisaiturtle' test(not ResourceRaidDuel(brain),'other personality') brain.NemesisPersonality='nemesisai'
brain.path=false test(not ResourceRaidDuel(brain),'island') brain.path=true
roster.enemies[2]={} test(not ResourceRaidDuel(brain),'team game') roster.enemies[2]=nil
local original=roster.enemies
function IsAlly(a,b)return a==1 and b==2 end
roster.enemies={{GetArmyIndex=function()return 1 end},{GetArmyIndex=function()return 2 end}}
brain.M28ODistToNearestEnemyBase=655 test(ResourceRaidDuel(brain),'wide solo vs two')
brain.M28ODistToNearestEnemyBase=599 test(not ResourceRaidDuel(brain),'close solo vs two')
brain.M28ODistToNearestEnemyBase=655
function IsAlly()return false end
test(not ResourceRaidDuel(brain),'no free for all raiding')
brain.M28ODistToNearestEnemyBase=1000 roster.enemies=original
M28Overseer.bNoRushActive=true test(not ResourceRaidDuel(brain),'no rush') M28Overseer.bNoRushActive=nil
local route=PlanResourceRaid(1,1,start,goal,nil)
test(route and route.resource and not route[3],'two-leg raid ends at resource')
test(math.abs(route[1][3])>=64 and math.abs(route[2][3])>=80,'genuine lateral route')
test(calls<=4,'bounded path queries')
test(PlanResourceRaid(1,1,start,goal,route.side).side~=route.side,'alternate viable lane')
for _,key in {'HasDangEnemy','WZNearEnemies','ESDFTo',
    'NrEnLRT','EnA2GT','PacAre'} do
    if key=='PacAre' then M28Map.tAllPlateaus[1].M28PlateauLandZones[1][key]=true
    else state[key]=key=='HasDangEnemy' or key=='WZNearEnemies' or 1 end
    test(not PlanResourceRaid(1,1,start,goal,nil),key)
    state[key]=nil M28Map.tAllPlateaus[1].M28PlateauLandZones[1][key]=nil
end
state.ECTotal=121 test(not PlanResourceRaid(1,1,start,goal,nil),'combat risk') state.ECTotal=nil
nuke=true test(not PlanResourceRaid(1,1,start,goal,nil),'nuke') nuke=false
blocked=true test(not PlanResourceRaid(1,1,start,goal,nil),'outside playable') blocked=false
detour=true test(not PlanResourceRaid(1,1,start,goal,nil),'long path') detour=false
collapse=true test(not PlanResourceRaid(1,1,start,goal,nil),'route returns through center') collapse=false
M28Map.tMassPoints={{400,0,20}} test(not PlanResourceRaid(1,1,start,goal,nil),'central resources are not flank targets')
M28Map.tMassPoints={{400,0,150}}
-- Insert a dangerous zone strictly between the path vertices. A vertex-only
-- check would miss it, while the 28-unit samples must reject the route.
M28Map.tAllPlateaus[1].M28PlateauLandZones[2]={Subteam={{ESDFTo=100}}}
M28Map.GetPlateauAndLandZoneReferenceFromPosition=function(p)
    return 1,(p[1]>190 and p[1]<250) and 2 or 1
end
test(not PlanResourceRaid(1,1,start,goal,nil),'threat between nav vertices')
""")
    check(prefix+' resource raid dispatch and release', fixture+planner+r"""
local legacyCalls=0
local function PlanApproach() legacyCalls=legacyCalls+1 return end
"""+split+keep+r"""
local units={}
for i=1,10 do units[i]=tank(i) end
local main=SplitWing({},state,1,1,1,units)
test(table.getn(main)==6,'send four and retain six')
test(legacyCalls==0,'large duel bypasses central fallback')
test(roster.NemesisNextWing==355,'team dispatch cooldown')
local wing
for _,u in units do if u.M28OrdersLastOrders then wing=u break end end
test(wing and table.getn(wing.M28OrdersLastOrders)==2,'resource objective is final order')
test(wing.M28OrdersLastOrders[1].iM28AdvanceUntil>tick and wing.M28OrdersLastOrders[1].NemesisWing,'existing ownership deadline')
test(KeepWing(wing,wing.M28OrdersLastOrders[1],state,1,tick),'preserve movement')
state.ECTotal=1
test(not KeepWing(wing,wing.M28OrdersLastOrders[1],state,1,tick),'release immediately on combat contact')
state.ECTotal=nil
wing.health=40 wing.M28UnitTimeLstRetr=tick
test(not KeepWing(wing,wing.M28OrdersLastOrders[1],state,1,tick),'retreat overrides raid')
wing.M28UnitTimeLstRetr=nil wing.health=100
test(not KeepWing(wing,wing.M28OrdersLastOrders[1],state,1,1000),'deadline releases raid')
roster.NemesisNextWing=nil state.NemesisNextRoute=nil
local fresh={}
for i=1,8 do fresh[i]=tank(i) fresh[i].attached=true end
test(SplitWing({},state,1,1,1,fresh)==fresh,'transport cargo stays untouched')
for i=1,8 do fresh[i].attached=false end
state.NemesisNextRoute=nil
detour=true
test(SplitWing({},state,1,1,1,fresh)==fresh,'failed search retains all units')
test(roster.NemesisNextWing==320,'failed search throttled across zones')
test(legacyCalls==0,'failed raid does not fall back to middle')
detour=false roster.NemesisNextWing=nil state.NemesisNextRoute=nil
M28Map.iMapSize=512
test(SplitWing({},state,1,1,1,fresh)==fresh and legacyCalls==1,'small map uses existing planner')
state.NemesisNextRoute=nil roster.NemesisNextWing=nil fresh[1].attached=true
test(SplitWing({},state,1,1,1,fresh)==fresh and legacyCalls==1,'large wing excludes cargo')
fresh[1].attached=false fresh[1].M28OrdersLastOrders={{type=1},{type=2}}
test(SplitWing({},state,1,1,1,fresh)==fresh and legacyCalls==1,'large wing keeps queued orders')
fresh[1].M28OrdersLastOrders=nil state.NemesisNextRoute=nil roster.NemesisNextWing=nil
PlanApproach=function()return {{100,0,0},{150,0,0},label=1,length=150,side=1} end
for _,u in fresh do u.M28OrdersLastOrders={{1,{100,0,0}}} end
M28Orders.IssueTrackedMove=function()end
test(SplitWing({},state,1,1,1,fresh)==fresh and roster.NemesisNextWing==tick+6,'refused first step')
for _,u in fresh do
    test(not u.M28OrdersLastOrders[2] and not u.M28OrdersLastOrders[1].NemesisWing,'existing order unaltered')
end

""")

check('wide solo front scope', r"""
local function pair() return LandDuel(brain,M28Team,M28Map,M28Overseer,true) end
local allies=true
local function player(id)return {GetArmyIndex=function()return id end} end
function IsAlly(a,b)return a==2 and b==3 and allies end
brain.M28ODistToNearestEnemyBase=655
roster.enemies={player(2),player(3)}
test(pair(),'two allied opponents')
for _,faction in {1,2,4} do
 brain.faction=faction
 tick=359 test(not pair(),'existing opening for other factions')
 tick=360 test(pair(),'shared wide expansion after opening')
end
tick=65 brain.faction=3
test(not LandDuel(brain,M28Team,M28Map,M28Overseer),'other duel rules stay closed')
allies=false test(not pair(),'free for all') allies=true
brain.M28ODistToNearestEnemyBase=449 test(not pair(),'close spawn') brain.M28ODistToNearestEnemyBase=655
M28Map.iMapSize=512 test(not pair(),'small map') M28Map.iMapSize=1024
roster.enemies[6]=player(6) test(not pair(),'sparse 1v3') roster.enemies[6]=nil
roster.friends[4]=player(4) test(not pair(),'allied player') roster.friends[4]=nil
brain.path=false test(not pair(),'island') brain.path=true
brain.Human=true test(not pair(),'human') brain.Human=nil
brain.NemesisPersonality='nemesisaiturtle' test(not pair(),'specialist') brain.NemesisPersonality='nemesisai'
M28Overseer.bNoRushActive=true test(not pair(),'no rush') M28Overseer.bNoRushActive=nil
roster.enemies[2]=player(2) test(not pair(),'duplicate army') roster.enemies[2]=player(3)
test(pair(),'valid again')
""")


for prefix, ai in (('standalone', root/'lua/AI'), ('mixed', root/'hook/mods/m28-variant/lua/AI')):
    land = (ai/'M28Land.lua').read_text()
    route = land[land.index('local function Advancing('):land.index('local function NemesisManageCombatUnitsInLandZone(')]
    check(prefix+' forward support against fortified positions', r"""
M28Map.subrefLZPathingToOtherLZEntryRef='PathRfLZ'
M28Map.subrefLZPathingToOtherLandZones='PathLZ'
M28Map.subrefLZNumber=1
M28Map.subrefLZPath=2
M28Map.subrefPlateauLandZones='M28PlateauLandZones'
M28Map.subrefLZTeamData='Subteam'
M28Map.subrefLZTAlliedCombatUnits='AllComb'
M28Map.subrefMidpoint='Midpoint'
M28Map.subrefTThreatEnemyCombatTotal='ECTotal'
M28UnitInfo.refiDFRange='M28UDFR'
M28UnitInfo.refiTimeLastTriedRetreating='M28UnitTimeLstRetr'
M28UnitInfo.refiLastWeaponEvent='M28LastWep'
M28UnitInfo.GetCombatThreatRating=function(units)
    local total=0
    for _,u in units do total=total+u.power end
    return total
end
local M28Orders={reftiLastOrders='M28OrdersLastOrders',subrefiOrderType=1,subreftOrderPosition=2,
    refiOrderIssueMove=1,refiOrderIssueAttack=3,refiOrderIssueAggressiveMove=4}
local M28Utilities={GetDistanceBetweenPositions=function(a,b) return math.abs(a[1]-b[1]) end}
categories.EXPERIMENTAL=32
local function EntityCategoryContains(category,id) return category==32 and id=='xrl0403' end
local zones={}
M28Map.tAllPlateaus={{M28PlateauLandZones=zones}}
local function tank(power)
    local u={M28UDFR=22,power=power,M28OrdersLastOrders={{4,{90,0,0}}}}
    function u:GetPosition() return {40,0,0} end
    function u:IsIdleState() return self.idle end
    function u:IsUnitState(state) return self[state] end
    function u:GetHealth() return self.hp or 100 end
    function u:GetMaxHealth() return 100 end
    function u:GetFractionComplete() return 1 end
    return u
end
local function sector(id, units, threat)
    zones[id]={Midpoint={100,0,0},Subteam={{AllComb=units,ECTotal=threat},{ECTotal=500}}}
end
local lead,borrowed=tank(6100),tank(1900)
sector(1,{tank(90000)},0)
sector(2,{lead,borrowed},1300)
sector(3,{tank(600),borrowed},1700)
sector(4,{tank(100)},22000)
sector(5,{tank(80000)},0)
local origin=zones[1]
""" + route + r"""
local function net(team, units) return ForwardSupport(origin,1,1,4,team or 1,units or {}) end
test(net()==0,'no route recorded')
origin.PathRfLZ={[4]=2}
test(net()==0,'no route table')
local route={4,{2,3,4}}
origin.PathLZ={{5,{5}},route}
test(net()==5600,'use intermediate zones and mobile direct fire only')
test(net(1,{borrowed})==3700,'exclude already assigned troops')
test(net(1,{lead,borrowed})==0,'no surplus after borrowing')
lead.M28OrdersLastOrders={{1,{90,0,0}}}
lead.M28UDFR=65 lead.UnitId='url0303'
test(net()==0,'ordinary troop transfer')
lead.UnitId='xrl0403' lead.M28UDFR=59
test(net()==0,'shorter range experimental transfer')
lead.M28UDFR=60
test(net()==5600,'experimental closing to firing range')
test(net(1,{lead})==0,'experimental already assigned to this formation')
lead.M28UnitTimeLstRetr=tick-1 test(net()==0,'retreating experimental') lead.M28UnitTimeLstRetr=nil
lead.M28OrdersLastOrders={{1,{10,0,0}}}
test(net()==0,'experimental moving away')
lead.M28OrdersLastOrders={{1}}
test(net()==0,'missing move destination')
lead.M28UDFR=22 lead.M28OrdersLastOrders={{4,{90,0,0}}}
for _,field in {'Dead','NemesisRecovery','Attached','idle'} do
    lead[field]=true test(net()==0,'ignore '..field) lead[field]=nil
end
lead.hp=60 test(net()==0,'damaged') lead.hp=nil
lead.M28UnitTimeLstRetr=tick-3 test(net()==0,'retreat') lead.M28UnitTimeLstRetr=nil
lead.M28OrdersLastOrders={{4,{10,0,0}}}
test(net()==0,'attack move away from target')
lead.M28OrdersLastOrders={{3}}
test(net()==0,'stale attack')
lead.M28LastWep=tick-3 test(net()==5600,'engaged')
lead.M28OrdersLastOrders={{4,{90,0,0}}}
test(net(2)==0,'no enemy or negative support')
test(net(3)==0,'no intel for this team')
route[2]={1,2,3,4}
test(net()==5600,'never count the current formation twice')
route[2]={4}
test(net()==0,'adjacent sector')
route[2]={2,8,4}
test(net()==0,'missing sector')
route[2]={2,4}
test(net()==6700,'one intervening force')
route[1]=5
test(net()==0,'stale route index')
origin.PathRfLZ={}
test(net()==0,'missing target')
local cost,close,advance=FirebasePressure(1,8000,6500,4200)
test(cost==3800 and close==2300 and advance,'single supported firebase')
cost,close,advance=FirebasePressure(2,12000,9500,11000)
test(cost==12000 and close==9500 and not advance,'overlapping firebases')
cost,close,advance=FirebasePressure(1,4100,900,2000)
test(cost==2100 and close==0 and not advance,'small force never waives retreat')
""")

for layout in ('lua/AI', 'hook/mods/m28-variant/lua/AI'):
    ai = root/layout
    building = (ai/'M28Building.lua').read_text()
    start = building.index('    local lost = OnMexDeath')
    event = building[start:building.index('\nend\n', start)]
    land = (ai/'M28Land.lua').read_text()
    start = land.index('    local supportRadius =')
    tactics = land[start:land.index('    local control = ManageCombatUnitsInLandZone',start)]
    check(layout+' outnumbered reinforcements', """
brain.NemesisOutnumbered=true
roster.enemies[2]={}
roster.M28TeamEnemyBrains=roster.enemies
local screen=9
categories.COMMAND=20 categories.DEFENSE=5 categories.DIRECTFIRE=8 categories.MOBILE=1 categories.ENGINEER=2
local function EntityCategoryContains(cat,id)
    return (cat==screen and id=='tank') or (cat==30 and id=='strong')
end
local refoAssignedUnitToGuard,refiRaidingTargetZone='M28LAMAAToG','M28LRdTr'
local M28Orders={bDontConsiderCombinedArmy=true,reftiLastOrders='M28OrdersLastOrders',refiOrderIssueMove=1,
    refiOrderIssueAggressiveMove=4,subrefiOrderType=1,subreftOrderPosition=2}
local M28Utilities={
    GetDistanceBetweenPositions=function(p,q)return math.abs(p[1]-q[1])end,
    GetAngleFromAToB=function(a,b)return a[1]>b[1] and -1 or 1 end,
    MoveInDirection=function(p,angle,d)return {p[1]+angle*d,0,20} end}
M28UnitInfo.refiDFRange='M28UDFR'
M28UnitInfo.IsUnitValid=function(u)return u and not u.Dead end
M28Map.subrefLZbCoreBase='ZCore'
M28Map.subrefbEnemiesInThisOrAdjacentLZ='NearbyEnemies'
M28Conditions.IsTargetNearActiveNukeTarget=function()return brain.nuke end
M28Conditions.IsLocationInPlayableArea=function()return not brain.edge end
local function seenContact(brain,u)return not u.hidden end
local function unit(x)
    local u={UnitId='tank',x=x,M28UDFR=18}
    function u:GetHealth()return self.hp or 50 end
    function u:GetMaxHealth()return 100 end
    function u:GetPosition()assert(not self.hidden)return {self.x,0,20}end
    function u:GetAIBrain()return self.owner or brain end
    function u:IsUnitState(key)return self[key]end
    function u:GetFractionComplete()return 1 end
    function u:IsIdleState()return not self.M28OrdersLastOrders and not self.busy end
    function u:CanPathTo(p)return not self.blocked end
    return u
end
local a,b,c,d=unit(100),unit(119),unit(120),unit(94)
local state={NearbyEnemies=true}
local friends,foes={a},{b,c}
brain.reserve=unit(47)
function brain:GetUnitsAroundPoint(cat,p,r,side)
    if side=='Enemy' then
        if p[1]<100 and self.flank then return {b,c,self.flank} end
        return foes
    end
    if cat==categories.COMMAND then return brain.acu and {brain} or {} end
    if r==90 then return {a,brain.reserve} end
    if cat~=screen then return brain.helper and {brain} or {} end
    return friends
end
local replacement={{3,{85,0,20}}}
local sent=0
function M28Orders.UpdateRecordedOrders(u)
    if u.diverted then u.M28OrdersLastOrders=replacement end
end
function M28Orders.IssueTrackedMove(u,p,delta,queue)
    assert(u==a and p[1]<100 and (queue or u.M28OrdersLastOrders))
    if u.reject then return end
    sent=sent+1
    u.M28OrdersLastOrders={{1,p}}
end
""" + tactics + """
local all={a}
local function run(now,units)return regroup(state,1,units or all,now or 210)end
local function protect(obj,k,value)
    local old=obj[k]
    obj[k]=value
    a.NemesisContactCheck=nil
    test(run()==all and sent==0,'leave untouched '..k)
    obj[k]=old
end
protect(brain,'NemesisOutnumbered',false)
protect(roster.enemies,2,nil)
protect(roster.enemies,3,{})
protect(brain,'NemesisLostMex',{{p={190,0,20},expires=290}})
protect(brain,'Human',true)
protect(brain,'NemesisFallback',true)
protect(brain,'NemesisSeaUntil',true)
protect(state,'ZCore',true)
protect(state,'NearbyEnemies',false)
test(run(301)==all,'opening only')
for _,key in {'M28UnitSpecialMicroActive','M28LAMAAToG','M28LRdTr','NemesisRecovery','NemesisBattery','Attached','blocked','busy','reject'} do
    protect(a,key,true)
end
protect(a,'owner',{})
protect(a,'UnitId','other')
protect(a,'NemesisWingUntil',240)
protect(a,'M28OrdersLastOrders',replacement)
protect(a,'M28OrdersLastOrders',{{1},{1}})
protect(a,'M28OrdersLastOrders',{{4,iM28AdvanceUntil=300}})
protect(brain,'reserve',nil)
protect(brain,'reserve',unit(145))
protect(brain,'helper',true)
protect(a,'hp',49)
protect(b,'hidden',true)
protect(c,'x',135)
protect(b,'UnitId','strong')
protect(brain,'acu',true)
protect(brain,'flank',unit(67))
protect(brain,'edge',true)
protect(brain,'nuke',true)
protect(M28Orders,'bDontConsiderCombinedArmy',false)
friends={a,d}
a.NemesisContactCheck=nil
test(run()==all and sent==0,'fight at parity')
friends={a}
a.NemesisContactCheck=nil a.diverted=true
test(run()==all and a.M28OrdersLastOrders==replacement and sent==0,'respect a changed order on refresh')
a.diverted=nil a.M28OrdersLastOrders=nil a.NemesisContactCheck=nil
d.UnitId='other' b.owner={}
brain.flank=unit(67) brain.flank.hidden=true
brain.NemesisLostMex={{p={120,0,20},expires=200},{p={191,0,20},expires=340}}
local rest=run(220,{d,a,b})
test(rest[1]==d and rest[2]==b and not rest[3] and sent==1,'only withhold an accepted move')
test(sent==1,'no inference from a hidden second threat')
brain.flank=nil
test(not run(222)[1] and sent==1,'one brief step without a second order')
test(run(225)==all and sent==1,'release promptly with a cooldown')
a.M28OrdersLastOrders={{4,{130,0,20}}}
test(not run(231)[1] and sent==2,'new contact after cooldown')
a.hp=25 a.NemesisContactCheck=nil a.M28OrdersLastOrders=nil
d.UnitId='tank' friends={a,d} foes[3]=unit(116)
test(not run(244)[1] and sent==3,'a damaged tank can disengage with nearby cover')
a.M28OrdersLastOrders=replacement
test(run(232)==all and a.M28OrdersLastOrders==replacement,'new attack overrides withdrawal')
""")

    start = land.index('    -- Recover recently lost extractors')
    review = land[start:land.index('    local manageFront=', start)]
    check(layout+' guarded extractor recovery', """
local ArmyBrains, __blueprints = {brain,enemy}, {worker={}}
local function GetTerrainHeight() return 1 end
local function GetSurfaceHeight() return 1 end
local calls,commands,tracked=0,0,0
local function OnMexDeath(...) calls=calls+1 return 'native' end
local p={10,1,10}
local screen=9
local function seenContact(b,u)return b.identified end
local tank,builder={},{}
local M28Utilities={
    IsTableEmpty=function(t)return not t or not next(t)end,
    GetDistanceBetweenPositions=function(a,b)return math.abs(a[1]-b[1])end}
local M28Engineer={refActionBuildMex=5,refbPrimaryBuilder='busy',reftQueuedBuildings='queue',
    refiAssignedAction='job',NemesisBuilderExposed=function(b,pos)return pos[1]==b.danger end,
    NemesisMexUnsafe=function() return false end, CanBuildAtLocation=function()return not brain.reserved end,
    GetLocationToMoveForConstruction=function()return p end,
    TrackEngineerAction=function(u,action)assert(u==builder and action==5)tracked=tracked+1 u.job=action u.M28EngAssignedAction=1 end,
    ClearEngineerTracking=function(u)u.job=nil u.M28EngAssignedAction=nil end}
-- The standalone build inlines the order keys.
local M28Orders={bDontConsiderCombinedArmy=true,reftiLastOrders='M28OrdersLastOrders',refiOrderCount='M28OrdersCount',
    subreftOrderPosition=2,subrefsOrderBlueprint=4}
function M28Orders.IssueTrackedMoveAndBuild(u,site,id)
    commands=commands+1
    if not brain.reject then
        u.M28OrdersLastOrders={{[4]=id,[2]=site}}
        u.M28OrdersCount=1
    end
end
M28Conditions.IsTargetNearActiveNukeTarget=function()return false end
M28Map.GetPlateauAndLandZoneReferenceFromPosition=function()return 1,1 end
M28Map.GetLandOrWaterZoneData=function()return {},{} end
M28UnitInfo.refCategoryMex=7
M28UnitInfo.IsUnitValid=function(u)return u and not u.Dead end
M28UnitInfo.IsUnitRestricted=function()return false end
function brain:CheckBlockingTerrain(a,b,arc)assert(arc=='none')return self.ridge or a[1]==self.blockedObserver end
function brain:GetCurrentUnits(cat)return self.reserve and 5 or 1 end
local NavUtils={PathTo=function(layer,start,finish)
    if brain.routeBlocked then return nil end
    local route=brain.bend and {brain.bend,finish} or {finish}
    return route,table.getn(route),math.abs(start[1]-finish[1])
end}
function brain:GetArmyIndex()return 1 end
function brain:GetUnitsAroundPoint(cat,p,r,side)
    if side=='Enemy' then return {enemy} end
    if cat==screen then
        if self.reserve and r>120 then return self.reserve end
        if self.reserve and r==38 then return self.neighbors or self.reserve end
        if self.reserve and r==112 and self.near then return {self.near} end
        if self.second then return {tank,self.second} end
        return self.remote and {} or {tank}
    end
    if cat==7 then return self.rebuilt and {self} or {} end
    if self.other then return {builder,self.other} end
    return {builder}
end
function brain:CanBuildStructureAt()return not self.occupied end
for _,unit in {tank,builder} do
    function unit:GetAIBrain()return brain end
    function unit:GetFractionComplete()return 1 end
    function unit:GetPosition()return {self.x or 10,1,10} end
    function unit:IsUnitState(s)return s==self.state end
    function unit:GetHealth()return 100 end
    function unit:GetMaxHealth()return 100 end
end
function tank:GetBlueprint()return {Intel={VisionRadius=16}}end
function builder:IsPaused()return false end
function builder:IsIdleState()return true end
function builder:CanBuild()return true end
function builder:CanPathTo()return not self.blocked end
function brain:GetFractionComplete()return self.foundation and 0.5 or 1 end
local nativeCategory=EntityCategoryContains
local function EntityCategoryContains(cat,id)return cat==screen and id=='tank' or nativeCategory(cat,id)end
local function Ready(u)return not u.busy end
tank.UnitId='tank'
function tank:IsIdleState()return not self.M28OrdersLastOrders end
function tank:CanPathTo()return not self.blocked end
M28Utilities.GetAngleFromAToB=function()return 0 end
M28Utilities.MoveInDirection=function(p,a,d)return {p[1]+d,1,p[3]}end
M28Orders.subrefiOrderType=1
M28Orders.refiOrderIssueAggressiveMove=4
M28Orders.refiOrderIssueMove=1
function M28Orders.UpdateRecordedOrders(u)end
local advances,clears=0,0
function M28Orders.IssueTrackedAggressiveMove(u,dest,tolerance,append)
    assert(append or u.M28OrdersLastOrders)
    if u.reject then return end
    advances=advances+1
    u.M28OrdersLastOrders={{4,dest}}
end
function M28Orders.IssueTrackedClearCommands(u)
    clears=clears+1
    u.M28OrdersLastOrders=nil
end
""" + event + review + """
tick=300
local function lostAt(army,complete,duplicate)
    assert(OnMexDeath(p,'worker',1,army,complete,duplicate)=='native')
end
-- A raid is a short opportunity, not a reason to send the army back.
do
    local function review(t)
        tick=t
        if brain.NemesisRaidSites then reviewRaidSites(brain,1,t) end
    end
    categories.MOBILE=screen
    lostAt(2,true) lostAt(1,false) lostAt(1,true,true)
    brain.Human=true lostAt(1,true) brain.Human=nil
    test(calls==4 and not brain.NemesisRaidSites,'ignore foreign, incomplete, repeated and player losses')
    lostAt(1,true) lostAt(1,true)
    test(calls==6 and brain.NemesisRaidSites and not brain.NemesisLostMex,'duel uses local observers only')
    tank.x=12 builder.x=50
    review(302)
    test(commands==0,'wait after the loss')
    brain.remote=true review(304) brain.remote=false
    tank.x=27 review(308) tank.x=12
    tank.state='Attached' review(312) tank.state=nil
    brain.ridge=true review(316) brain.ridge=nil
    brain.danger=10 review(320) brain.danger=nil
    brain.identified=true review(324) brain.identified=false
    brain.occupied=true review(328) brain.occupied=false
    builder.x=82 review(332) builder.x=50
    brain.danger=30 review(336) brain.danger=nil
    builder.busy=true review(340) builder.busy=false
    test(commands==0,'require vision, clear approach, vacant pad and available local worker')
    brain.reject=true review(344) brain.reject=false
    review(345) review(346)
    test(commands==1 and tracked==0 and brain.NemesisRaidSites,'retry refused job without order spam')
    review(348) review(352)
    test(commands==2 and tracked==1 and not brain.NemesisRaidSites and advances==0,'one accepted rebuild, no tank orders')
    lostAt(1,true) brain.rebuilt=true review(356) brain.rebuilt=false
    test(not brain.NemesisRaidSites and commands==2,'respect allied construction')
    lostAt(1,true) review(506)
    test(not brain.NemesisRaidSites and commands==2,'expire old raid markers')
    lostAt(1,true) M28Map.bIsCampaignMap=true review(510) M28Map.bIsCampaignMap=nil
    test(not brain.NemesisRaidSites and commands==2,'release on lost team authority')
    brain.NemesisOutnumbered=true tick=720 lostAt(1,true)
    test(brain.NemesisRaidSites and not brain.NemesisLostMex,'later losses use only local recovery')
    brain.NemesisFallback=true review(724) brain.NemesisFallback=nil
    tick=1200 lostAt(1,true)
    test(not brain.NemesisRaidSites,'no new raid jobs after the opening and midgame')
    -- Isolate the order budget from the number of free builders.
    local originalRebuild, issued = rebuild, {}
    rebuild=function(b,s,t,extended)
        assert(not issued[s.p] and extended==(t==880))
        issued[s.p]=t
        s.builder={}
        commands=commands+1
    end
    tick=870
    for i=1,10 do OnMexDeath({8+i,1,10},'worker',i,1,true,false) end
    review(874) review(874) review(875)
    test(commands==5 and brain.NemesisRaidSites,'three orders max per review')
    review(876) review(878)
    test(commands==11 and brain.NemesisRaidSites,'keep trips short during a burst')
    review(880)
    test(commands==12 and not brain.NemesisRaidSites,'allow a longer trip for last isolated loss')
    rebuild=originalRebuild
    calls,commands,tracked,tick=0,0,0,300
    builder.x,builder.job,builder.M28OrdersLastOrders,builder.M28OrdersCount,builder.M28EngAssignedAction=nil,nil,nil,nil,nil
    tank.x,categories.MOBILE,brain.NemesisRaidCheck=nil,nil,nil
end
lostAt(2,true) lostAt(1,false) lostAt(1,true,true)
test(calls==3 and not brain.NemesisLostMex,'native callback always runs, irrelevant events ignored')
lostAt(1,true)
brain.NemesisSiteCheck=500
local function run(t)tick=t reviewLostMex(brain,1,t)end
run(302)
test(commands==0,'do not rush the death location')
run(304)
test(commands==0,'unseen takeover leaves normal construction alone')
brain.identified=true run(306) brain.identified=false
test(commands==0,'visible enemy blocks dispatch')
tank.x=29 run(308) tank.x=14
test(commands==0,'outside tank vision')
brain.occupied=true run(310) brain.occupied=false
test(commands==0,'enemy still occupies marker')
builder.x=30 brain.danger=20 run(312) brain.danger=nil
builder.blocked=true run(314) builder.blocked=false
brain.reserved=true run(316) brain.reserved=false
builder.busy=true run(318) builder.busy=false
builder.state='Reclaiming' run(320) builder.state=nil
test(commands==0,'dangerous routes, reservations and active builders protected')
brain.reject=true run(322) brain.reject=false
test(commands==1 and tracked==0,'refused order claims no job')
run(324) run(334)
test(commands==2 and tracked==1 and brain.NemesisSiteCheck==500,'accepted job debounced independently')
brain.rebuilt=true run(336)
test(not brain.NemesisLostMex,'allied foundation releases site')
lostAt(1,true) brain.rebuilt=false run(490)
test(not brain.NemesisLostMex and commands==2,'expired site forgotten')

-- The enemy holds a lost site. A genuine spare approaches, then holds
-- within sight through the foundation. Danger and new orders take priority.
brain.remote=true
builder.x=70
tank.x=65
lostAt(1,true)
local function borrow(t)
    tick=t
    return screenMex({},1,{tank},t)[1]==nil
end
run(494)
test(not borrow(494),'unseen enemy cannot trigger a sortie')
brain.identified=true
brain.danger=10 run(496)
test(not borrow(496),'defended site')
brain.danger=nil run(498)
tank.busy=true
test(not borrow(498),'tank with prior assignment')
tank.busy=nil tank.blocked=true
test(not borrow(498),'no land route')
tank.blocked=nil
local attack={{4,{-25,1,10}}}
tank.M28OrdersLastOrders=attack
test(not borrow(498) and tank.M28OrdersLastOrders==attack,'protect attack on a different objective')
tank.M28OrdersLastOrders={{1,p}}
test(not borrow(498),'preserve move already aimed at marker')
tank.M28OrdersLastOrders={{1,{90,1,10}}}
test(not borrow(498),'do not reverse a passing unit')
tank.M28OrdersLastOrders=nil tank.reject=true
test(not borrow(498) and not brain.NemesisMexDetail,'refused tank order retains roster')
tank.reject=nil
test(borrow(498) and borrow(499) and advances==1 and commands==2,'one guard and no engineer while occupied')
tank.x=17 run(500)
test(commands==2,'arrival alone is insufficient')
brain.identified=false run(502)
test(commands==2,'wait for a second clear observation')
run(504)
test(commands==3 and tracked==2 and borrow(504),'covered approach reaches a delayed worker')
brain.rebuilt=true brain.foundation=true run(506)
test(brain.NemesisMexDetail and borrow(506),'hold for construction')
brain.foundation=nil run(508)
test(not brain.NemesisMexDetail and clears==1 and not brain.NemesisLostMex,'release on completion')

brain.rebuilt=false brain.identified=true tank.x=65
lostAt(1,true) run(512)
tank.M28OrdersLastOrders={{1,{-45,1,10}}}
test(borrow(512),'use a transit move passing through the site')
local replacement={{3,p}}
tank.M28OrdersLastOrders=replacement
run(514)
test(not brain.NemesisMexDetail and tank.M28OrdersLastOrders==replacement and clears==1,'preserve new movement')
tank.M28OrdersLastOrders=nil
lostAt(1,true) run(518)
tank.M28OrdersLastOrders={{4,p}}
test(borrow(518),'screen the same attack objective off the build pad')
lostAt(1,true) run(520)
test(not brain.NemesisMexDetail and clears==2,'a second loss cannot strand an old guard')
run(522)
test(borrow(522),'eligible after delay')
brain.danger=10 run(524)
test(not brain.NemesisMexDetail and clears==3 and commands==3,'abort on threat without sending worker')
brain.danger=nil
local function coveredJob(t)
    lostAt(1,true)
    tank.x=65 brain.identified=true
    run(t+4)
    test(borrow(t+4),'eligible reserve')
    tank.x=17 brain.identified=false
    run(t+6) run(t+8)
end
coveredJob(524)
test(commands==4 and tracked==3,'new tracked trip')
brain.danger=70 run(534) brain.danger=nil
test(not brain.NemesisMexDetail and not builder.M28OrdersLastOrders and not builder.job,'cancel exposed approach')
coveredJob(534)
test(commands==5 and tracked==4,'retry on independent loss')
builder.M28OrdersLastOrders=replacement run(544)
test(not brain.NemesisMexDetail and builder.M28OrdersLastOrders==replacement,'leave reassigned engineer alone')
brain.identified=true lostAt(1,true) tank.x=65 run(548)
test(borrow(548),'last guard dispatched')
run(720)
test(not brain.NemesisMexDetail and not brain.NemesisLostMex,'deadline releases guard and record')
-- A lost marker is beyond the local response. The first candidate cannot
-- reach it. A second spare can approach, but a worker must wait in fog.
tick=350
brain.NemesisLostMexCheck=nil
brain.NemesisReserveCheck=nil
brain.remote=true
brain.identified=false
brain.occupied=true
builder.x=104
builder.M28OrdersLastOrders=nil
builder.job=nil
tank.x=169
tank.M28OrdersLastOrders=nil
local blocked={}
for k,v in tank do blocked[k]=v end
blocked.x=135
blocked.blocked=true
local rear={}
for k,v in tank do rear[k]=v end
rear.x=180
rear.blocked=true
brain.reserve={blocked,tank,rear}
brain.bend={220,1,10}
test(not safeApproach(brain,tank:GetPosition(),p,159),'reject excessive land detour')
brain.bend={180,1,10}
test(safeApproach(brain,tank:GetPosition(),p,159)==181,'account for a bend in the path')
brain.danger=169
test(not safeApproach(brain,tank:GetPosition(),p,159),'resample after turning')
brain.danger=nil brain.bend=nil
local sent=commands
lostAt(1,true)
run(356)
test(not brain.NemesisMexDetail,'allow a local response before scouting')
brain.identified=true brain.near=rear run(358)
test(not brain.NemesisMexDetail,'keep local response ahead of the reserve')
brain.near=nil brain.routeBlocked=true run(360)
brain.identified=false run(366)
test(not brain.NemesisMexDetail,'no blind trip with an unknown route')
brain.routeBlocked=false brain.danger=147 run(372)
test(not brain.NemesisMexDetail,'enemy on route outside midpoint')
brain.danger=nil brain.neighbors={tank,blocked} run(378)
test(not brain.NemesisMexDetail,'keep two other defenders before borrowing')
brain.neighbors=nil
run(384)
local assignment=brain.NemesisMexDetail
test(assignment and assignment.escort==tank and not blocked.M28OrdersLastOrders,'next pathable spare covers the site')
run(386)
test(brain.NemesisMexDetail==assignment and commands==sent,'scout survives the next site review')
tank.x=17 run(388)
test(not assignment.covered and commands==sent,'unbuildable marker stays closed')
brain.occupied=false run(390)
brain.identified=true run(392)
test(not assignment.covered and brain.NemesisMexDetail==assignment and commands==sent,'late contact resets clearance')
brain.identified=false run(394)
test(commands==sent,'recheck after enemy disappears')
run(396)
test(commands==sent+1 and assignment.builder==builder,'send distant worker under cover')
brain.danger=104 run(398)
test(not brain.NemesisMexDetail and not builder.job,'cancel endangered rebuild en route')
brain.danger=nil

-- A departing screen cannot be the only replacement for a defender.
local dest={320,1,10}
tank.x=169
blocked.M28OrdersLastOrders={{1,dest}}
test(not localCover(brain,tank:GetPosition(),tank,2),'outgoing tank does not cover home')
blocked.M28OrdersLastOrders=nil
test(not localCover(brain,tank:GetPosition(),tank,3),'preserve core garrison')
test(localCover(brain,tank:GetPosition(),tank,2),'two spares remain in quiet territory')
tank.M28OrdersLastOrders={{1,dest}}
blocked.M28OrdersLastOrders={{4,dest}}
test(not localCover(brain,tank:GetPosition(),tank,2),'a committed attack is not a spare')
blocked.M28OrdersLastOrders={{1,dest},{1,p}}
test(not localCover(brain,tank:GetPosition(),tank,2),'a queued route is not a spare')
blocked.M28OrdersLastOrders={{1,dest}}
test(localCover(brain,tank:GetPosition(),tank,2),'a moving group can spare an outgoing reinforcement')
tank.M28OrdersLastOrders=nil blocked.M28OrdersLastOrders=nil


-- A new threat on the remaining route invalidates our move, not a later order.
brain.identified=true
lostAt(1,true)
run(404)
test(brain.NemesisMexDetail and brain.NemesisMexDetail.escort==tank,'dispatch a new reserve')
brain.danger=147 run(410)
test(not brain.NemesisMexDetail and not tank.M28OrdersLastOrders,'recheck remaining route')
brain.danger=nil
lostAt(1,true)
run(416)
tank.x=17 brain.identified=false brain.ridge=true
run(418) run(420)
test(brain.NemesisMexDetail and not brain.NemesisMexDetail.covered and commands==sent+1,'ridge prevents clearance')
brain.ridge=nil
run(422)
test(brain.NemesisMexDetail.covered==422 and commands==sent+1,'observe unobstructed ground again')
brain.danger=82 run(424)
test(commands==sent+1,'refuse an unsafe worker path while holding the pad')
brain.danger=nil run(426)
test(commands==sent+2,'guarded worker after second unobstructed review')
tank.M28OrdersLastOrders=replacement
run(428)
test(not brain.NemesisMexDetail and not builder.job and tank.M28OrdersLastOrders==replacement,'release the worker on escort diversion')
tank.M28OrdersLastOrders=nil
tank.x=169 brain.identified=true
tick=630
lostAt(1,true) run(634)
test(not brain.NemesisMexDetail,'no trip that misses the response window')

-- A repelled raid can leave an empty extractor pad. No confirmed
-- takeover is required when the same defender stays in vision range.
tick=500
brain.remote=false
brain.reserve=nil
brain.near=nil
brain.NemesisLostMexCheck=nil
brain.occupied=false
brain.identified=false
tank.x=18
builder.x=38
builder.job=nil
builder.M28OrdersLastOrders=nil
local before=commands
lostAt(1,true)
run(504) run(506)
test(commands==before,'do not build on a brief sighting')
tank.x=65 run(508) tank.x=18 run(510) run(512)
test(commands==before,'interrupted sight must restart the wait')
brain.ridge=true run(514)
test(commands==before,'a ridge blocks the handoff')
brain.ridge=false brain.danger=10 run(516)
test(commands==before,'no advance into a dangerous pad')
brain.danger=nil run(518)
test(commands==before,'require renewed safe cover')
run(520)
test(commands==before+1 and builder.job==5,'claim an empty pad after the patrol secures it')
run(522) run(524)
test(commands==before+1,'do not duplicate a rebuild in progress')
brain.rebuilt=true run(526) brain.rebuilt=false
builder.job=nil builder.M28OrdersLastOrders=nil
lostAt(1,true)
run(530) run(535) run(537)
test(commands==before+1,'a gap between reviews resets the watch')
lostAt(1,true)
brain.occupied=true run(541)
test(commands==before+1,'occupied ground cannot be treated as vacant')
run(543) run(545)
test(commands==before+1,'the site is still occupied')
brain.occupied=false builder.state='Reclaiming' run(547)
test(commands==before+1,'do not pull engineers off active reclaim')
builder.state=nil builder.x=105 run(549)
test(commands==before+1,'avoid distant commitments without an assigned escort')
builder.x=70 run(551)
test(commands==before+1,'one defender cannot cover the longer trip')
local extra={}
for k,v in tank do extra[k]=v end
brain.second=extra
extra.x=27 run(553)
test(commands==before+1,'second defender must be within sight')
extra.x=19 extra.state='Attached' run(555)
test(commands==before+1,'attached unit does not add cover')
extra.state=nil brain.blockedObserver=19 run(557)
test(commands==before+1,'second defender behind terrain does not extend the radius')
brain.blockedObserver=nil
extra.GetHealth=function()return 59 end
run(559)
test(commands==before+1,'a damaged defender does not extend the radius')
extra.GetHealth=tank.GetHealth
run(561)
test(commands==before+2 and builder.job==5,'two healthy defenders enable the longer response')
brain.rebuilt=true run(563) brain.rebuilt=false
builder.job=nil builder.M28OrdersLastOrders=nil
lostAt(1,true)
run(567)
local _,watch=next(brain.NemesisLostMex)
test(watch.spotter==extra,'keep the patrol observer selection order')
run(569) brain.identified=true run(571)
test(commands==before+2,'enemy occupation supersedes patrol clearance')
brain.identified=false run(573) run(575)
test(commands==before+2,'existing post-occupation safety radius retained')
builder.x=35 run(577)
test(commands==before+3,'short rebuild remains available after occupation')
brain.rebuilt=true run(579) brain.rebuilt=false
builder.job=nil builder.M28OrdersLastOrders=nil
lostAt(1,true)
run(583) run(585)
extra.Dead=true run(587)
test(commands==before+3,'a replacement defender must start its own watch')
extra.Dead=nil run(589) run(591)
test(commands==before+4,'returning support does not interrupt a healthy observer')
brain.rebuilt=true run(593) brain.rebuilt=false
builder.job=nil builder.M28OrdersLastOrders=nil
builder.state='Reclaiming'
lostAt(1,true)
for t=597,619,2 do run(t) end
builder.state=nil run(621) run(623)
test(commands==before+4,'aging empty pad leaves expansion orders alone')
brain.identified=true run(625)
brain.identified=false run(627) run(629)
test(commands==before+5,'a delayed enemy takeover still gets the usual response')
brain.rebuilt=true run(631) brain.rebuilt=false
builder.job=nil builder.M28OrdersLastOrders=nil
lostAt(1,true)
run(635) run(637) run(639)
test(commands==before+6,'freshly lost pad permits a new attempt')
builder.job=nil builder.M28OrdersLastOrders=nil
run(665) run(667) run(669)
test(commands==before+6,'a diverted order cannot reopen the early response window')
brain.identified=true run(671)
brain.identified=false run(673) run(675)
test(commands==before+7,'a real takeover supersedes a diverted early order')

-- The normal zone logic gets first refusal. Approaching troops renew
-- that opportunity, while a stalled screen must eventually yield it.
brain.rebuilt=true run(677) brain.rebuilt=false
builder.job=nil builder.M28OrdersLastOrders=nil
tick=370
brain.NemesisLostMexCheck=nil
brain.NemesisReserveCheck=nil
brain.second=nil
brain.remote=true
brain.identified=true
brain.occupied=true
brain.reserve={blocked,tank,rear}
brain.near=blocked
blocked.x=104
rear.x=148
tank.x=169
builder.x=86
local count=commands
lostAt(1,true)
run(374) run(378)
test(not brain.NemesisMexDetail,'wait for the local zone')
blocked.x=90 run(380) run(382) run(386)
test(not brain.NemesisMexDetail,'progress toward the site renews the local response')
run(388)
local relief=brain.NemesisMexDetail
test(relief and relief.escort==tank and relief.rally,'stalled local screen can no longer suppress a pathable reserve')
test(commands==count and not blocked.M28OrdersLastOrders,'no engineer in front of the relief tank')
brain.danger=147 run(394)
test(not brain.NemesisMexDetail and not relief.relief and not relief.closest,'route danger releases the tank and resets progress')
brain.danger=nil
tank.x=85
blocked.x=95
rear.x=99
brain.near=tank
lostAt(1,true)
run(398) run(402)
test(not brain.NemesisMexDetail,'first wait applies to a nearby reserve too')
brain.neighbors={blocked,tank}
run(406)
test(not brain.NemesisMexDetail,'do not empty the nearer garrison')
brain.neighbors=nil
run(412)
test(brain.NemesisMexDetail and brain.NemesisMexDetail.escort==tank,'nearby spare can cover an unanswered request')
brain.danger=10 run(414)
test(not brain.NemesisMexDetail and commands==count,'enemy fire cancels the trip before dispatch')
brain.danger=nil
brain.identified=false
brain.occupied=false
brain.reserve=nil
brain.near=nil
brain.remote=false

-- A confirmed occupation has been cleared by a regular patrol.
tick=420
brain.NemesisLostMexCheck=nil
brain.NemesisReserveCheck=nil
brain.identified=true
brain.second=nil
builder.job=nil builder.M28OrdersLastOrders=nil
builder.x=96
tank.x=18
local sentBefore=commands
lostAt(1,true)
run(424)
brain.identified=false
run(426) run(428) run(430)
test(commands==sentBefore,'do not extend on a brief patrol sighting')
brain.ridge=true run(432)
test(commands==sentBefore,'ridge blocks extended patrol response')
brain.ridge=nil brain.routeBlocked=true run(434)
test(commands==sentBefore,'no remote engineer along an unverified route')
brain.routeBlocked=false brain.danger=74 run(436)
test(commands==sentBefore,'check intermediate points on the builder route')
brain.danger=nil
builder.state='Reclaiming' run(438)
test(commands==sentBefore,'leave an active reclaimer in place')
builder.state=nil
local other={}
for k,v in builder do other[k]=v end
other.x=18 other.state='Building'
brain.other=other run(440)
test(commands==sentBefore,'an engineer on site prevents redundant remote dispatch')
brain.other=nil
builder.x=124 run(442)
test(commands==sentBefore,'ordinary patrol has a shorter reach than a dedicated escort')
builder.x=96 run(444)
test(commands==sentBefore+1 and builder.job==5,'stable cover permits one distant builder')
run(446) run(448)
test(commands==sentBefore+1,'avoid duplicate long trips')
brain.rebuilt=true run(450) brain.rebuilt=false
builder.job=nil builder.M28OrdersLastOrders=nil
brain.identified=true
lostAt(1,true)
run(454)
brain.identified=false
run(456) run(458)
tank.x=60 run(460) tank.x=18 run(462) run(464)
test(commands==sentBefore+1,'lost vision restarts the patrol wait')
brain.identified=true run(466) brain.identified=false
run(468) run(470) run(472)
test(commands==sentBefore+1,'renewed occupation restarts clearance')
run(474)
test(commands==sentBefore+2,'fresh uninterrupted cover reopens the route')
tank.x=60 run(476)
test(builder.job==5,'a passing patrol can leave a still safe route')
brain.danger=74 run(480) brain.danger=nil
test(not builder.job and not builder.M28OrdersLastOrders,'withdraw an exposed builder after the patrol moves on')

local function patrolTrip(t)
    tick=t
    tank.x=18
    builder.job=nil builder.M28OrdersLastOrders=nil
    brain.identified=true
    lostAt(1,true)
    run(t+4)
    brain.identified=false
    for j=6,12,2 do run(t+j) end
    assert(builder.job==5)
end
patrolTrip(490)
brain.identified=true run(504) brain.identified=false
test(not builder.job and not builder.M28OrdersLastOrders,'reoccupation cancels an unfinished approach')
patrolTrip(520)
builder.M28OrdersLastOrders=replacement
brain.danger=10 run(534) brain.danger=nil
test(builder.M28OrdersLastOrders==replacement and builder.job==5,'never cancel a reassigned patrol builder')
patrolTrip(550)
brain.NemesisFallback=true run(564) brain.NemesisFallback=nil
test(not builder.job and not builder.M28OrdersLastOrders,'recall a distant builder during fallback')
patrolTrip(580)
brain.foundation=true brain.rebuilt=true run(594) brain.rebuilt=false brain.foundation=nil
test(builder.job==5 and builder.M28OrdersLastOrders,'do not interrupt construction at the marker')
-- A reserve already on site may admit a path beyond the initial radius,
-- with time to finish. Never extend recruitment or run past twelve minutes.
tick=310 brain.NemesisLostMexCheck=nil brain.NemesisReserveCheck=nil
builder.job=nil builder.M28OrdersLastOrders=nil builder.x=92
tank.x=169 tank.M28OrdersLastOrders=nil
blocked.x=135 rear.x=180
brain.identified=true brain.reserve={blocked,tank,rear} brain.remote=true
lostAt(1,true)
run(316)
local distant=brain.NemesisMexDetail
assert(distant and distant.rally)
tank.x=17 builder.x=140 brain.identified=false
run(392) run(394) run(396)
test(not builder.job,'keep original range until a sustained hold')
brain.danger=118 run(398)
test(not builder.job,'reject a dangerous extended route')
brain.danger=nil run(400)
test(builder.job==5 and distant.stop>distant.expires,'allow time to finish one remote rebuild')
run(462)
test(brain.NemesisMexDetail==distant and builder.job==5,'retain escort through the authorized extension')
run(distant.stop)
test(not brain.NemesisMexDetail and not builder.job,'release an unfinished trip at the extended deadline')
brain.identified=true tank.x=169 builder.x=92
tick=600 lostAt(1,true) run(606)
assert(brain.NemesisMexDetail)
tank.x=17 builder.x=140 brain.identified=false
run(650) run(656)
test(not builder.job,'decline a long trip that would outrun the opening window')




""")
    engineer = (ai/'M28Engineer.lua').read_text()
    start = engineer.index('    local unfinishedMex=GetPartCompleteBuildingInZone')
    retry = engineer[start:engineer.index('    -- Shoreline engineers', start)]
    check(layout+' unfinished extractor priority', """
local points={{bad=true},{bad=true},{}}
for _,u in points do
    u.UnitId='worker'
    function u:GetPosition()return self end
end
M28UnitInfo.refCategoryMex=1
function M28UnitInfo.IsUnitValid(u)return u~=nil end
local function NemesisMexUnsafe(owner,p)return owner and p.bad end
local function GetPartCompleteBuildingInZone(t,p,z,cat,water,skip)return points[(skip or 0)+1]end
""" + retry + """
local function get(water,n)return GetPartCompleteBuildingInZone(1,2,3,1,water,n)end
test(get(false)==points[3],'skip consecutive unsafe foundations')
test(get(true)==points[1],'preserve water behavior')
points[1].bad=false
test(get(false,1)==points[3],'respect existing caller offset')
points[3].bad=true
test(not get(false,1),'reject when no safe foundation remains')
""")

    orders = (ai/'M28Orders.lua').read_text()
    start = orders.index('    local capture = IssueTrackedCapture', orders.index('-- Starting a mex capture'))
    intercept = orders[start:orders.index('\nend\n', start)]
    check(layout+' contested mex capture', """
categories.MOBILE, categories.ENGINEER, categories.COMMAND, categories.SUBCOMMANDER = 1,1,0,0
M28UnitInfo.refCategoryReclaimable = 1
M28UnitInfo.IsUnitValid = function(u) return u and not u.Dead end
local bDontConsiderCombinedArmy = true
local function import(path) return {Visible=function(b,u) return b==brain and not u.hidden end} end
local M28Utilities={GetDistanceBetweenPositions=function(p,q)return math.abs(p[1]-q[1])end}
local worker={UnitId='worker', x=0}
function worker:GetPosition()return {self.x,0,0}end
function worker:GetAIBrain()return brain end
function worker:IsUnitState(name)return self[name]end
function worker:GetBlueprint()return {Economy={MaxBuildDistance=5}}end
local function rival(x)
    return {UnitId='worker',x=x,GetPosition=worker.GetPosition,IsUnitState=worker.IsUnitState}
end
local close,far=rival(5),rival(8)
function brain:GetUnitsAroundPoint(cat,p,r,side)
    assert(cat==1 and r==8 and side=='Enemy')
    return {far,close}
end
local function IssueTrackedCapture(u,mex,q,reason,override)return 'capture' end
local reftiLastOrders,subrefiOrderType,subrefoOrderUnitTarget,refiOrderIssueReclaim = 'M28OrdersLastOrders',1,3,6
local forced,watch,onTick,attempts=nil,nil,nil,0
local function IssueTrackedReclaim(u,target,q,reason,override,force)
    assert(u==worker and not q and not override)
    forced=force
    u[reftiLastOrders]={{refiOrderIssueReclaim, nil, target}}
    attempts=attempts+1
    return target
end
local function WaitTicks(n)assert(n==1)onTick()end
local function ForkThread(fn,u,target,d,order)
    assert(u==worker and target==far and d==5.5)
    watch=function()fn(u,target,d,order)end
end
""" + intercept + """
local function decide(queued,reason,override)
    return IssueTrackedCapture(worker,{},queued,reason or 'CapT1Mx',override)
end
test(decide()=='capture','ordinary opening unchanged')
brain.NemesisOutnumbered=true
test(decide(true)=='capture' and decide(false,'CapE')=='capture' and decide(false,nil,true)=='capture','leave other orders alone')
test(decide()==close and forced and not watch,'prefer closest in-range engineer')
worker.Reclaiming=true
test(decide()==close and not forced,'avoid restarting an active reclaim')
worker.Reclaiming=false close.hidden=true
test(decide()==far and watch and not forced,'monitor a short approach')
local function finish(step,expected,description)
    local old=attempts
    onTick=step
    watch()
    test(attempts-old==expected,description)
end
finish(function()far.x=5 end,1,'retry once at beam range')
far.x=8
decide()
finish(function()worker.M28OrdersLastOrders={{6,nil,far}} far.x=5 end,0,'replacement order wins')
far.x=8
decide()
finish(function()far.hidden=true far.x=5 end,0,'abort on lost sight')
far.x=8 far.hidden=false
decide()
finish(function()worker.Reclaiming=true far.x=5 end,0,'leave an active beam alone')
worker.Reclaiming=false far.x=8
decide()
local ticks=0
finish(function()ticks=ticks+1 end,0,'no late retry')
test(ticks==9,'bound the watch')
far.Attached=true
test(decide()=='capture','no hidden or transported targets')
far.Attached=false
far.x=9
test(decide()=='capture','no distant pursuit')
close.hidden=false
worker.M28UnitSpecialMicroActive=true
test(decide()=='capture','respect active micro')
worker.M28UnitSpecialMicroActive=false
tick=721
test(decide()=='capture','opening deadline')
""")
