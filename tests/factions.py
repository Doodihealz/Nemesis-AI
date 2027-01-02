"""Faction decisions in the emitted standalone and shared policies."""
import os
from pathlib import Path
import subprocess
import sys

root = Path(sys.argv[1])
standalone = root / 'lua/AI'


def exercise(source):
    subprocess.run([os.environ['VM'], '/dev/stdin'], input=source, text=True, check=True, timeout=15)


# Use the actual key names as the optimized standalone build inlines them.
setup = """
local M28Team={tTeamData={},subreftoFriendlyActiveM28Brains='M28TeamFriendlyM28Brains',
  refiConstructedExperimentalCount='M28ConstructedExpCount',subrefbTeamHasOmniVision='M28TeamHaveOmni',
  reftM28ACUs='M28FriendlyACUs',subrefbTeamIsStallingMass='M28TeamStallingMass'}
local M28UnitInfo={refFactionSeraphim=4,reftAssignedPlateauAndLandZoneByTeam='M28UnitPlateauAndZone',
  iT2RadarSize=120,IsUnitValid=function(u)return not u.dead end,
  refbSpecialMicroActive='M28UnitSpecialMicroActive',refiGameTimeToResetMicroActive='M28UnitTimeToResetMicro'}
local M28Land={refoAssignedLandScout='M28ACULSc'}
local M28Map={refiSpareLandScouts='SpLndSc',refiRadarCoverage='RadCov',refPathingTypeLand='Land',
  subrefMexCountByTech='MexByTech',subrefiActiveMexUpgrades='ActiveMexUpgrades'}
local M28Economy={refiGrossEnergyBaseIncome='M28EnergyGrossIncome',refiGrossMassBaseIncome='M28MassGrossIncome',
  refiBrainResourceMultiplier='M28ResourceMod'}
local M28Utilities={GetDistanceBetweenPositions=function(a,b)return math.abs(a.x-b.x)end}
local NavUtils={GetLabel=function(layer,p) assert(layer=='Land') return p.label end}
local categories={SERAPHIM=4}
local function EntityCategoryContains(faction,id)return faction==id end
local function GetGameTimeSeconds()return 100 end
local refbDoingInitialBuildOrder='M28ACUInitialBO'
local reftBlueprintPriorityOverride='M28FactoryPreferredBlueprintByCategory'
local function army(f,slot)
    return {NemesisAI=true,GetFactionIndex=function()return f end,GetArmyIndex=function()return slot end}
end
local brain=army(4,1)
local function import()return {LandOwner=function()return brain end} end
local acu={x=30,label=5,M28UnitPlateauAndZone={[2]={7,9}},GetPosition=function(u)return u end}
local factory={UnitId=4,x=0,label=5,GetPosition=acu.GetPosition,GetAIBrain=function()return brain end}
local team={M28ConstructedExpCount=0,M28TeamFriendlyM28Brains={brain},M28FriendlyACUs={acu}}
M28Team.tTeamData[2]=team
local state={SpLndSc=0,RadCov=20}
local function GetLandZoneSupportCategoryWanted(u,t,s,pl,base,target,aa,sh,st,ab,combat,indirect,skip)
    assert(u==factory and t==2 and s==state and base==6 and aa and not sh and st and not ab and combat and not indirect)
    return not skip
end
local function AdjustBlueprintForOverrides(b,u,id,s,tech)
    assert(u==factory and s==state and tech==3)
    if u.switch and id=='uel0303' then
        local p=b[reftBlueprintPriorityOverride]
        p.url0303,p.xel0305=nil,1
        return 'xel0305'
    end
    return id
end
local function ACUActionBuildMex(b,u,r)return r end
local calls=0
local function GetACUEarlyGameOrders(b,u)calls=calls+1 return 'parent' end
"""

checks = """
local function scout()return GetLandZoneSupportCategoryWanted(factory,2,state,7,6,9,true,false,true,false,true,false,true)end
for slot=1,8 do
    for f=1,4 do
        team.M28TeamFriendlyM28Brains={brain,army(f,slot)}
        assert(scout()==(f==4),'allied faction, independent of slot')
    end
end
for _,case in {{acu,'M28ACULSc',true},{acu,'dead',true},{acu,'label',7},{acu,'x',201},
    {team,'M28TeamHaveOmni',true},{team,'M28ConstructedExpCount',1},{factory,'UnitId',1},
    {state,'SpLndSc',1},{state,'RadCov',130},{brain,'NemesisAI',false},{acu.M28UnitPlateauAndZone[2],2,8}} do
    local obj,key=case[1],case[2]
    local old=obj[key] obj[key]=case[3] assert(not scout(),key) obj[key]=old
end
acu.label=nil factory.label=nil assert(not scout(),'unknown island')
local function switch(active,allowed)
    brain.NemesisAI=active factory.switch=allowed
    local p={uel0303=1,url0303=3}
    brain[reftBlueprintPriorityOverride]=p
    local choice=AdjustBlueprintForOverrides(brain,factory,'uel0303',state,3)
    assert(choice==(allowed and 'xel0305' or 'uel0303'))
    return p
end
local p=switch(true,true)
assert(p.xel0305==1 and not p.uel0303 and p.url0303==3)
p=switch(true,false) assert(not p.xel0305 and p.uel0303==1 and p.url0303==3)
p=switch(false,true) assert(p.uel0303==1 and not p.url0303,'other mod unchanged')
brain.NemesisAI=true acu.M28ACUInitialBO=true
brain.M28EnergyGrossIncome=11 brain.M28MassGrossIncome=6
assert(ACUActionBuildMex(brain,acu)==30 and ACUActionBuildMex(brain,acu,15)==15)
brain.M28EnergyGrossIncome=12 assert(not ACUActionBuildMex(brain,acu))
brain.M28EnergyGrossIncome=11 brain.M28MassGrossIncome=5 assert(not ACUActionBuildMex(brain,acu))
acu.M28UnitSpecialMicroActive=true acu.M28UnitTimeToResetMicro=100.1
GetACUEarlyGameOrders(brain,acu) assert(calls==0)
acu.M28UnitTimeToResetMicro=99 assert(GetACUEarlyGameOrders(brain,acu)=='parent')
acu.M28UnitTimeToResetMicro=-1 assert(GetACUEarlyGameOrders(brain,acu)=='parent')
acu.M28UnitTimeToResetMicro=104 brain.NemesisAI=false assert(GetACUEarlyGameOrders(brain,acu)=='parent')
assert(calls==3)
"""

for path in (standalone, root / 'hook/mods/m28-variant/lua/AI'):
    factory = (path / 'M28Factory.lua').read_text()
    start = factory.index('    local adjust = AdjustBlueprintForOverrides')
    policy = factory[start:factory.index('\nend\n', start)]
    acu = (path / 'M28ACU.lua').read_text()
    start = acu.index('    local buildMex = ACUActionBuildMex')
    opening = acu[start:acu.index('    -- With one land opponent', start)]
    exercise(setup + policy + '\n' + opening + checks)
    print('Passed production, scout support and commander checks in', path.name)

# Only the standalone parent owns the inline economic gateway condition.
engineer = (standalone / 'M28Engineer.lua').read_text()
start = engineer.index('    if (aiBrain[', engineer.index('    --Build quantum gateway if using a mod'))
condition = engineer[start + len('    if '):engineer.index(' or ((', start)]
exercise(setup + """
local iTeam=2
local tLZTeamData={MexByTech={0,0,4}}
local function economic(aiBrain)
    return """ + condition + """
end
for slot=1,8 do
    for f=1,4 do
        local b=army(f,slot)
        b.M28ResourceMod=1.5 assert(economic(b)==(f~=4))
        b.M28ResourceMod=1 assert(not economic(b))
    end
end
""")
print('Passed standalone economic gateway checks')
