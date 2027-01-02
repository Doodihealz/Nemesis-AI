"""Exercise emitted event callbacks when armies, map cells or targets disappear."""
from pathlib import Path
import os
import re
import subprocess
import sys

root = Path(sys.argv[1])


def block(folder, module, marker):
    source = (folder / ('M28' + module + '.lua')).read_text()
    start = source.index(marker)
    return source[start:source.index('\nend\n', start) + 5]


# The modules each have their own globals in game. Bind the small set of
# field keys used by the extracted callbacks to distinct names here.
setup = """
local function refs() return setmetatable({}, {__index=function(_,k) return k end}) end
M28Team=refs() M28Map=refs() M28Economy=refs() M28UnitInfo=refs()
M28Profiler={FunctionProfiler=function()end}
M28Orders={bDontConsiderCombinedArmy=false}
function IsDestroyed(u) return u.destroyed end
function M28UnitInfo.IsUnitValid(u) return u and not u.Dead end
function GetGameTimeSeconds() return 200 end
local b={NemesisAI=true,M28Team=1,BrainType='AI',mass=90,max=90,M28MassNetIncome=-1}
function b:IsDefeated() return self.eliminated end
local other={BrainType='AI',M28Team=2,IsDefeated=b.IsDefeated}
local ally={BrainType='AI',M28Team=1,IsDefeated=b.IsDefeated,NemesisAI=true}
local data={[subreftoFriendlyActiveM28Brains]={b},[subrefiActiveM28BrainCount]=1,[subreftiPrevTeamNetMass]={}}
tTeamData={data}
"""

economy = """
M28UnitInfo.refCategoryEnergyStorage=1 M28UnitInfo.refCategoryParagon=2 M28UnitInfo.refCategoryQuantumOptics=4
M28Map.bMapLandSetupComplete=true M28Map.bWaterZoneInitialCreation=true
function b:GetEconomyStored(kind) if kind=='MASS' then return self.mass end return 30 end
function b:GetEconomyStoredRatio(kind) if kind=='MASS' then return self.mass/self.max end return 0.5 end
function b:GetCurrentUnits() return 0 end
M28Economy.refiNetMassBaseIncome='M28MassNetIncome'
function M28Economy.GetMassStorageMaximum(brain,live)
    assert(live and brain==b and brain.mass>0)
    return brain.max
end
local inherited,overflow,calls=0,0,0
function TeamEconomyRefresh() inherited=inherited+1 end
function ForkThread(worker,team)
    assert(team==1)
    calls=calls+1
    if worker==M28Economy.ManageMassOverflow then overflow=overflow+1 end
end
"""
samples = """
b.M28MaxMassStorage=650
TeamEconomyRefresh(1)
assert(data[subrefiTeamAverageMassPercentStored]==0.2 and overflow==0 and calls==2)
b.M28MassNetIncome=4
data[subreftoFriendlyActiveM28Brains]={b,{BrainType='Human'}, {BrainType='AI',M28IsDefeated=true}}
TeamEconomyRefresh(1)
assert(data[subrefiTeamAverageMassPercentStored]==0.5 and data[subreftiPrevTeamNetMass][2]==-1)
b.mass=0
TeamEconomyRefresh(1)
assert(data[subrefbTeamIsStallingMass] and data[refiTimeOfLastMassStall]==200)
b.mass=720 b.max=740
TeamEconomyRefresh(1)
assert(overflow==1 and data[subrefiTeamMassStored]==720 and data[subrefiTeamNetMass]==4)
data[subreftoFriendlyActiveM28Brains]={other}
TeamEconomyRefresh(1)
assert(inherited==1)
data[subreftoFriendlyActiveM28Brains]={}
TeamEconomyRefresh(1)
assert(calls==9 and inherited==1)
"""

zones = """
M28Team.NemesisZoneManager=NemesisZoneManager
local function dispatch(brain,team,a,c)
    assert(team==1 and a==12 and c==7)
    return brain
end
ManageAllLandZones=dispatch ManageSpecificLandZone=dispatch ManageSpecificWaterZone=dispatch
function ManageAllWaterZones(brain,team) assert(team==1) return brain end
"""
handoff = """
for _,fn in {ManageAllLandZones,ManageSpecificLandZone,ManageAllWaterZones,ManageSpecificWaterZone} do
    b.eliminated=false
    assert(fn(b,1,12,7)==b)
    b.eliminated=true
    data[subreftoFriendlyActiveM28Brains]={b}
    assert(not fn(b,1,12,7))
    data[subreftoFriendlyActiveM28Brains]={b,ally}
    assert(fn(b,1,12,7)==ally and fn(other,1,12,7)==other)
end
b.eliminated=false
"""

events = """
subrefPondWaterZones='PondWZ' subrefPlateauLandZones='M28PlateauLandZones'
subrefWZTeamData='PWZTeam' subrefLZTeamData='Subteam'
local plateau,zone=1,2
function GetPlateauAndLandZoneReferenceFromPosition() return plateau,zone end
function GetWaterZoneFromPosition() return 3 end
function M28Map.GetClosestPlateauOrZeroAndZoneToPosition() return plateau,zone end
local u={GetAIBrain=function()return b end,GetPosition=function()return {0,0,0} end}
function GetACUOrder(brain,unit) assert(unit==u) return 42 end
function UpdateZoneM28AllMexByTech(brain,p,z,dead,delay) return delay end
function ReserveLocationsForGameEnder(unit) return unit end
function RecordPartBuiltMex(engineer,unit) return unit end
function IsTMDProtectingUnitFromTML(defense,unit,launcher,size,origin)
    assert(not launcher or not launcher.destroyed)
    return origin or launcher
end
"""
callbacks = """
assert(not GetACUOrder(b,u) and not UpdateZoneM28AllMexByTech(b,1,2,nil,10))
assert(not RecordPartBuiltMex(nil,u) and not ReserveLocationsForGameEnder(u))
tAllPlateaus={{M28PlateauLandZones={[2]={Subteam={}}}}}
assert(not GetACUOrder(b,u))
tAllPlateaus[1].M28PlateauLandZones[2].Subteam[1]={}
assert(GetACUOrder(b,u)==42 and UpdateZoneM28AllMexByTech(b,1,2,nil,10)==10)
assert(RecordPartBuiltMex(nil,u)==u and ReserveLocationsForGameEnder(u)==u)
plateau=0 zone=0
tiPondByWaterZone={[3]=1}
assert(not RecordPartBuiltMex(nil,u))
tPondDetails={{PondWZ={[3]={PWZTeam={{}}}}}}
assert(RecordPartBuiltMex(nil,u)==u and not ReserveLocationsForGameEnder(u))
zone=3
assert(GetACUOrder(b,u)==42 and UpdateZoneM28AllMexByTech(b,0,3,nil,11)==11)
local launcher,origin={},{}
assert(IsTMDProtectingUnitFromTML({},u,launcher)==launcher)
launcher.destroyed=true
assert(not IsTMDProtectingUnitFromTML({},u,launcher))
assert(IsTMDProtectingUnitFromTML({},u,launcher,1,origin)==origin)
assert(not IsTMDProtectingUnitFromTML({Dead=true},u,launcher,1,origin))
u.destroyed=true
assert(not GetACUOrder(b,u) and not IsTMDProtectingUnitFromTML({},u,launcher,1,origin))
"""

for folder in (root/'hook/mods/m28-variant/lua/AI', root/'lua/AI'):
    def code(module, marker):
        return block(folder, module, marker)

    script = ''.join([
        setup, economy, code('Team','-- Eradication keeps'), samples,
        code('Team','function NemesisZoneManager('), zones,
        code('Land','-- Reselect at batch entry'), code('Navy','-- Reselect at batch entry'), handoff,
        events, code('Map','function NemesisZoneTeam('), code('Map','function NemesisStructureZoneReady('),
        'M28Map.NemesisZoneTeam=NemesisZoneTeam M28Map.NemesisStructureZoneReady=NemesisStructureZoneReady\n',
        code('ACU','-- Keep existing orders while'), code('Economy','-- A late capture or death'),
        code('Building','-- The launch platform can die'), code('Building','-- Shield reservations belong'),
        code('Engineer','-- A capture can arrive before'), callbacks,
    ])
    # The standalone optimizer inlines these field names. Load the same
    # values into the mock team module for symbolic and inlined accesses.
    team = (root / 'lua/AI/M28Team.lua').read_text()
    fields = re.findall(r"(?m)^\s*((?:sub)?ref\w+)\s*=\s*'([\w]+)'", team)
    script = ''.join(f"{key}='{value}'\n" for key,value in fields if key in script) + script
    subprocess.run([os.environ['VM'],'/dev/stdin'],input=script,text=True,check=True,timeout=15)
    print('Passed economy, defeat, team handoff, zone and missile callbacks in',folder.relative_to(root))
