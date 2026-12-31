"""Run the upstream behavior changes in both FA-Remaster VM module layouts."""
from pathlib import Path
import os,sys,subprocess
mod=Path(sys.argv[1])
for root in ('lua/AI','hook/mods/m28-variant/lua/AI'):
    def policy(name,file):
        s=(mod/root/('M28'+name+'.lua')).read_text()
        start = {'pursue': '    local function pursuitTolerance(',
                 'upgrades': '    local cleanUpgrades = RemovePreferredUpgradesThatWeAlreadyHave',
                 'rally': '    local originalRally = GetNearestWaterRallyPoint'}[file]
        i = s.index(start)
        return s[i:s.index('\n    end\n',i)+9]
    lua="""
local checks,old=0,0
local function check(ok) checks=checks+1 assert(ok,'port check '..checks) end
local brain={NemesisAI=true}
local unit={M28ACUUpgradeCount=2,UnitId='ual0001',M28Active=true}
function unit:GetAIBrain() return brain end
function unit:GetPosition() return {0,0,0} end
function unit:GetBlueprint() return {Intel={VisionRadius=20}} end
local active={}
function unit:HasEnhancement(id) return active[id] end
local reftPreferredUpgrades,refiUpgradeCount='M28ACUPreferredUpgrades','M28ACUUpgradeCount'
local M28UnitInfo={reftiTimeOfLastEnhancementComplete='M28TLstECmpl',refbSpecialMicroActive='M28UnitSpecialMicroActive',
    IsUnitValid=function(u) return not u.dead end,refCategoryAllHQFactories=1}
local function GetGameTimeSeconds() return 100 end
local function RemovePreferredUpgradesThatWeAlreadyHave(acu,bp) old=old+1 end
""" +policy('ACU','upgrades')+ """
local bp={Enhancements={Nano={},Enhanced={Prerequisite='Nano'},Super={Prerequisite='Enhanced'},Final={Prerequisite='Super'},Gun={},Shield={}}}
local function path(want)
    unit.M28ACUPreferredUpgrades={'Nano','Gun','Enhanced','Super','Shield'}
    RemovePreferredUpgradesThatWeAlreadyHave(unit,bp)
    check(table.concat(unit.M28ACUPreferredUpgrades,',')==want)
end
active.Final=true path('Gun,Shield')
active.Final=nil active.Enhanced=true path('Gun,Super,Shield')
active.Enhanced=nil path('Nano,Gun,Enhanced,Super,Shield')
active.Super=true unit.M28TLstECmpl={Gun=99.51,Shield=99.5} path('Shield')
bp.Enhancements.Nano.Prerequisite='Enhanced' path('Shield')
bp.Enhancements.Nano.Prerequisite='Missing' path('Shield')
for _,k in {'Human','M28Easy','stock'} do
    if k=='stock' then brain.NemesisAI=nil else brain[k]=true end
    local before=old
    path('Nano,Gun,Enhanced,Super,Shield') check(old==before+1)
    brain[k]=nil brain.NemesisAI=true
end
local M28Map,M28Team,M28Overseer={},{},{}
local categories={UEF=1,NAVAL=2}
local function EntityCategoryContains(c,u) return (c==1 and u=='uel0001') or (c==2 and u=='yard') end
local function UpdateRecordedOrders(x) assert(x==unit) end
local bDontConsiderCombinedArmy=true
local reftiLastOrders,subrefiOrderType,subreftOrderPosition,refiOrderIssueMove='M28OrdersLastOrders',1,2,1
local M28Utilities={GetAngleFromAToB=function(a,b) return b[3] end,
    GetAngleDifference=function(a,b) return math.abs(a-b) end,GetDistanceBetweenPositions=function(a,b) return b[1] end}
""" +policy('Orders','pursue')+ """
local function chase(d,a,v) check(pursuitTolerance(unit,{d,0,a})==v) end
chase(12,1,0)
unit.M28OrdersLastOrders={{1,{10,0,10}}}
chase(26,14,10) chase(14,15,5) chase(16,17,3) chase(18,21,1)
unit.UnitId='uel0001' chase(11,10,0) unit.UnitId='ual0001'
unit.M28ACUUpgradeCount=0 chase(11,10,0) unit.M28ACUUpgradeCount=1
brain.NemesisAI=nil chase(11,10,0) brain.NemesisAI=true
unit.M28UnitSpecialMicroActive=true chase(11,10,0) unit.M28UnitSpecialMicroActive=nil
unit.M28OrdersLastOrders[2]={} chase(11,10,0) unit.M28OrdersLastOrders[2]=nil
unit.M28OrdersLastOrders[1][1]=3 chase(11,10,0)
local mid,spot={30,0,50},{18,0,42}
local function GetNearestWaterRallyPoint() return mid end
local ours,ok,land,unsafe=true,true,false,false
local function LandOwner() if ours then return brain end end
local M28Conditions={IsLocationInPlayableArea=function() return ok end,IsTargetNearActiveNukeTarget=function() return unsafe end}
local function GetTerrainHeight() if land then return 5 else return 0 end end
local function GetSurfaceHeight() return 3 end
local yard={UnitId='yard',built=1,GetPosition=unit.GetPosition,GetAIBrain=unit.GetAIBrain}
function yard:GetFractionComplete() return self.built end
M28Map.GetClosestPlateauOrZeroAndZoneToPosition=function(p) if p==mid then return 0,1 end return 0,2 end
M28Map.tiPondByWaterZone={1,1}
M28Map.subrefPondWaterZones='PondWZ' M28Map.subrefWZTeamData='PWZTeam' M28Map.subreftoLZOrWZAlliedUnits='Allies'
M28Map.tPondDetails={{PondWZ={{PWZTeam={{Allies={yard}}}}}}}
M28Utilities.MoveInDirection=function(p,a,d) assert(d==8) return spot end
""" +policy('Navy','rally')+ """
local function retreat(want) check(GetNearestWaterRallyPoint({},1,1,1)==want) end
retreat(spot) ours=false retreat(mid) ours=true ok=false retreat(mid) ok=true
land=true retreat(mid) land=false unsafe=true retreat(mid) unsafe=false
M28Map.tiPondByWaterZone[2]=2 retreat(mid) M28Map.tiPondByWaterZone[2]=1
yard.built=0.9 retreat(mid) yard.built=1 yard.dead=true retreat(mid) yard.dead=nil
brain.NemesisAI=false retreat(mid) brain.NemesisAI=true
spot={} retreat(mid) spot=nil retreat(mid)
print('Passed',checks,'commander queue, pursuit and naval rally checks')
"""
    subprocess.run([os.environ['VM'],'/dev/stdin'],input=lua,text=True,check=True)
