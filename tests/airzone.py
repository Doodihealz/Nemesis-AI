"""Exercise the real air availability adapter against missing playable zones."""
import os,subprocess,sys
from pathlib import Path
root=Path(sys.argv[1])
name='M28Air.lua'
setup=r"""
local n=0
local function test(b,what)n=n+1 if not b then error(what) end end
local brain={NemesisAI=true}
local other={M28AI=true}
M28Team={tAirSubteamData={{M28Brains={brain}}},subreftoFriendlyM28Brains='M28Brains'}
categories={EXPERIMENTAL=1}
M28UnitInfo={refCategoryBomber=2,IsUnitValid=function(u)return not u.Dead end}
function EntityCategoryContains(c,id)
 if c==1 then return id~='small' end
 if c==2 then return id~='ship' end
 return c=='bombers'
end
function import(x)return {}end
local calls=0
M28Conditions={IsLocationInPlayableArea=function(p)return p.inside end}
M28Map={GetClosestPlateauOrZeroAndZoneToPosition=function(p)calls=calls+1 if not p.inside then error('invalid lookup') end return p.land,p.zone end}
local function aircraft(id,x,z,inside,owner)
 local u={UnitId=id,pos={inside=inside,land=x,zone=z}}
 function u:GetAIBrain()return owner or brain end
 function u:GetPosition()return self.pos end
 return u
end
local land=aircraft('xsa0402',1,5,true)
local water=aircraft('modded',0,4,true)
local gone=aircraft('xsa0402',nil,nil,false)
local broken=aircraft('xsa0402',nil,3,true)
local empty=aircraft('modded',2,nil,true)
local illegal=aircraft('modded',2,0,true)
local small=aircraft('small',nil,nil,false)
local otherwing=aircraft('xsa0402',nil,nil,false,other)
local lows={small}
local special={land}
local all={land,gone,water,broken,empty,illegal,small,otherwing}
GetAvailableLowFuelAndInUseAirUnits=function(team,sub,category,torps,snipe)
 test(team==1 and sub==1 and torps==42 and snipe==true,'original argument contract')
 local copy={} for _,u in all do table.insert(copy,u) end
 return copy,lows,{},special
end
"""
check=r"""
local function inspect(c)return GetAvailableLowFuelAndInUseAirUnits(1,1,c or 'bombers',42,true)end
local free,low,busy,extra=inspect()
test(low==lows and extra==special,'retreat and specialty lists unchanged')
test(table.getn(free)==4 and free[1]==land and free[2]==water and free[3]==small and free[4]==otherwing,'preserve land, water, conventional and non-owner')
test(table.getn(busy)==4 and calls==5,'missing zones temporarily unavailable without off-map queries')
gone.pos={inside=true,land=3,zone=2}
free=inspect() test(free[2]==gone,'rejoin without leaked state')
calls=0
test(table.getn(inspect('fighters'))==8 and calls==0,'other categories stay native')
M28Team.tAirSubteamData[1].M28Brains={brain,other}
test(table.getn(inspect())==8 and calls==0,'mixed wings stay native')
M28Team.tAirSubteamData[1].M28Brains={other}
test(table.getn(inspect())==8 and calls==0,'opposing wing untouched')
print('Passed',n,'air zone checks')
"""
# The lean standalone copy inlines team keys. Execute both bindings with
# the same real keys so a fault in either implementation fails the suite.
for layout in ('lua/AI', 'hook/mods/m28-variant/lua/AI'):
    source = (root / layout / name).read_text()
    start = source.index('    local function DedicatedWing')
    helper = source[start:source.index('    local policy =', start)]
    code = source[source.index('    local availability =', start):source.index('    local standardIntercept =', start)]
    print(layout, flush=True)
    subprocess.run([os.environ['VM'], '/dev/stdin'], input=setup+helper+code+check,
                   text=True, check=True)
