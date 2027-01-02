"""Exercise live ACU cover candidates in actual FA Lua; no engine simulation."""
import os
from pathlib import Path
import subprocess
import sys

root = Path(sys.argv[1])
layouts = (root / 'lua/AI/M28Land.lua', root / 'hook/mods/m28-variant/lua/AI/M28Land.lua')
# Source mode is useful before assembly and never changes emitted/install files.
if (root / 'parts/M28Land/ZoneCombat.lua').exists():
    layouts = (root / 'parts/M28Land/ZoneCombat.lua',)
for path in layouts:
    source = path.read_text()
    helper = source[source.index('local function CanProtectACU('):source.index('local function NemesisManageCombatUnitsInLandZone(')]
    start = source.index('                function ProtectFriendlyACUInTroubleIfRelevant(')
    cover = source[start:source.index('                local iShorterRangeThreat', start)]
    # Exercise the producer independently as well as the cover consumer.
    start = source.index('                                        if not(bHaveACUInTroubleAndRecentlyInCombat) and tAdjLZTeamData')
    producer = source[start:source.index('                                        for iACU, oACU in tAdjLZTeamData', source.index('\n                                        end', start))]
    program = r'''
local function constants() return setmetatable({}, {__index=function(_,k)return k end}) end
M28Map=constants() M28UnitInfo=constants()
M28Map.refbACUInTrouble='AACTr'
M28Map.subrefAlliedACU='AACU'
M28Map.reftClosestFriendlyBase='ClosestFB'
M28Map.reftoNearestDFEnemies='NearestDF'
M28Map.subrefLZIslandRef='Island'
M28Map.subrefLZAdjacentLandZones='AdjLZ'
M28Map.subrefPlateauLandZones='M28PlateauLandZones'
M28Map.subrefLZTeamData='Subteam'
M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam='M28UnitPlateauAndZone'
M28UnitInfo.refiLastWeaponEvent='M28LastWep'
M28UnitInfo.refiDFRange='M28UDFR'
M28UnitInfo.IsUnitValid=function(u)return u and not u.Dead end
function IsDestroyed(u)return u.destroyed end
M28UnitInfo.GetUnitHealthPercent=function(u)assert(not u.Dead) return 1 end
local issued=0
M28Orders={IssueTrackedMove=function()issued=issued+1 end,IssueTrackedAttackMove=function()issued=issued+1 end}
function EntityCategoryContains()return false end
M28Utilities={IsTableEmpty=function(t)return not t or next(t)==nil end,
 ErrorHandler=function()error('unexpected missing cover target')end,
 MoveInDirection=function()return {0,0,0}end,GetAngleFromAToB=function()return 0 end,
 GetDistanceBetweenPositions=function()return 10 end}
M28Map.GetPlateauAndLandZoneReferenceFromPosition=function()return 1,1 end
function GetGameTimeSeconds() return 100 end
local iTeam,iPlateau,iLandZone=1,1,1
local bDebugMessages=false
local bHaveACUInTroubleAndRecentlyInCombat,bACUInCombatButProbablySafe,bGivenCombatUnitsOrders
local oNearestEnemyToFriendlyBase={}
local current={AACTr=true,AACU={},ClosestFB={0,0,0}}
local adjacent={AACTr=true,AACU={},NearestDF={{}}}
local tLZData={Island=7,AdjLZ={2}}
local tLZTeamData,tAdjLZTeamData=current,adjacent
M28Map.tAllPlateaus={{M28PlateauLandZones={
 {Island=7,Subteam={current}},
 {Island=7,Subteam={adjacent}},
 {Island=8,Subteam={{}}}}}}
local function acu(zone)
 return {M28UnitPlateauAndZone={{1,zone}},M28LastWep=100,
 GetHealth=function()return 1000 end,GetPosition=function()return {0,0,0}end}
end
''' + helper + cover + '''
local function poll()
 bGivenCombatUnitsOrders=false
 local units={{M28UDFR=20,GetPosition=function()return {0,0,0}end}}
 ProtectFriendlyACUInTroubleIfRelevant(units)
 if bGivenCombatUnitsOrders then assert(not units[1], 'cover removes units after orders')
 else assert(units[1], 'unavailable cover leaves units for ordinary combat') end
 return bHaveACUInTroubleAndRecentlyInCombat,bGivenCombatUnitsOrders
end
local live=acu(1)
local dead=acu(1) dead.Dead=true
local destroyed=acu(1) destroyed.destroyed=true
local unreachable=acu(3)
local otherPlateau=acu(1) otherPlateau.M28UnitPlateauAndZone={{2,1}}
local missing=acu(1) missing.M28UnitPlateauAndZone=nil
local missingZone=acu(999)
for _,invalid in {dead,destroyed,unreachable,otherPlateau,missing,missingZone} do
 assert(not CanProtectACU(invalid,1,1,7),'invalid candidate')
 current.AACU={invalid} adjacent.AACU={invalid}
 bHaveACUInTroubleAndRecentlyInCombat=nil
 assert(not poll(),'stale flags must not assert danger')
 bHaveACUInTroubleAndRecentlyInCombat=true
 assert(not poll(),'stale cached true must be recomputed')
 bHaveACUInTroubleAndRecentlyInCombat=nil
''' + producer + '''
 assert(not bHaveACUInTroubleAndRecentlyInCombat,'adjacent producer must reject invalid ACUs')
end
current.AACU={live} adjacent.AACU={dead}
bHaveACUInTroubleAndRecentlyInCombat=nil
local danger,orders=poll() assert(danger and orders,'reachable current ACU receives cover')
current.AACU={} adjacent.AACU={acu(2),dead,unreachable}
bHaveACUInTroubleAndRecentlyInCombat=nil
''' + producer + '''
assert(bHaveACUInTroubleAndRecentlyInCombat,'adjacent live combat ACU asserts danger')
local danger,orders=poll() assert(danger and orders,'reachable adjacent ACU receives cover')
adjacent.AACU[1].Dead=true
assert(not poll(),'death between threat scan and cover clears local danger')
assert(not poll(),'repeated call cannot reuse dead ACU through safe-combat branch')
assert(issued==2, 'only reachable current and adjacent ACUs receive real cover orders')
assert(current.AACTr and adjacent.AACTr,'do not erase shared zone flags')
'''
    result = subprocess.run([os.environ['VM'], '/dev/stdin'], input=program,
                            text=True, capture_output=True, timeout=20)
    if result.returncode:
        sys.exit(result.stdout + result.stderr)
    print('ACU cover candidates', path, 'PASS')
