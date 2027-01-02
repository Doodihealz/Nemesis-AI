"""Native FA Lua visibility and arithmetic parity for Nemesis blast scoring."""
import os
from pathlib import Path
import subprocess
import sys
root = Path(sys.argv[1]).resolve()
base = (root/'lua/AI/M28Logic.lua').read_text()
# Native implementations are retained in both runtime modes.
native = base[base.index('function IsTargetUnderShield('):base.index('\nfunction GetDamageFromOvercharge(')]
native += base[base.index('function GetDamageFromBomb('):base.index('\nfunction GetBestAOETarget(')]
module = root/'lua/AI/NemesisBlast.lua'
hook = (root/'hook/mods/m28-variant/lua/AI/M28Logic.lua').read_text()
code = r'''
-- Mirror the engine key strings. Lean standalone inlines them, mixed hooks use fields.
local checks,failures=0,0
local function check(ok,label) checks=checks+1 if not ok then failures=failures+1 print('FAIL:',label) end end
local now=100
function GetGameTimeSeconds()return now end
function IsEnemy(a,b)return a~=b end
function IsDestroyed(u)return not u or u.Dead end
local bp={}
local function cat(test)
 local c={test=test}
 return setmetatable(c,{__add=function(a,b)return cat(function(c)return a.test(c) or b.test(c) end)end,
 __sub=function(a,b)return cat(function(c)return a.test(c) and not b.test(c) end)end,
 __mul=function(a,b)return cat(function(c)return a.test(c) and b.test(c) end)end})
end
categories=setmetatable({},{__index=function(t,k)local c=cat(function(c)return k=='ALLUNITS' or c[k] end) rawset(t,k,c) return c end})
function EntityCategoryContains(category,id)return category.test(bp[type(id)=='table' and id.UnitId or id].CategoriesHash) end
function EntityCategoryFilterDown(category,units)local out={} for _,u in units or {} do if EntityCategoryContains(category,u.UnitId) then table.insert(out,u) end end return out end
local reads=0
local function readable(u)if u.enemy and not u.visible then reads=reads+1 error('hidden state read') end end
local function dist(a,b)local x,z=a[1]-b[1],a[3]-b[3]return math.sqrt(x*x+z*z)end
M28Utilities={IsTableEmpty=function(t)return not t or next(t)==nil end,GetDistanceBetweenPositions=dist}
M28Profiler={FunctionProfiler=function()end}
M28Overseer={refiRoughTotalUnitsInGame=0}
M28Team={tTeamData={[1]={}},refbAssassinationOrSimilar='M28TAsACU',reftEnemyACUs='M28EnemyACUs',subreftoFriendlyActiveM28Brains='M28TeamFriendlyM28Brains'}
M28Building={reftoShieldsProvidingCoverage='M28BuildShieldsCoveringUnit',GetArtiValueFactorForShotFailures=function()return 0.75 end}
M28UnitInfo=setmetatable({},{__index=function(t,k)
 if string.sub(k,1,11)=='refCategory' then return categories[string.sub(k,12)] end
 return k
end})
local function addCategory(name,expr)M28UnitInfo['refCategory'..name]=expr end
addCategory('MobileLand',categories.MOBILE*categories.LAND) addCategory('Structure',categories.STRUCTURE)
addCategory('AllNavy',categories.NAVAL) addCategory('AllAir',categories.AIR)
addCategory('MobileLandShield',categories.MOBILE*categories.LAND*categories.SHIELD)
addCategory('FixedShield',categories.STRUCTURE*categories.SHIELD) addCategory('SML',categories.NUKE)
addCategory('SMD',categories.ANTIMISSILE*categories.TECH3) addCategory('Gunship',categories.GROUNDATTACK*categories.AIR)
addCategory('Satellite',categories.SATELLITE) addCategory('Battleship',categories.BATTLESHIP) addCategory('Volatile',categories.VOLATILE)
function M28UnitInfo.IsUnitValid(u)return u and not u.Dead end
function M28UnitInfo.CanSeeUnit(b,u)return u.visible end
function M28UnitInfo.GetCurrentAndMaximumShield(u)readable(u) return u.MyShield and u.MyShield.health or 0,u.MyShield and u.MyShield.max or 0 end
function M28UnitInfo.GetUnitMassCost(u)readable(u)return bp[u.UnitId].Economy.BuildCostMass end
function M28UnitInfo.GetBlueprintFromID(id)return bp[id] end
local state={EnA2GT=100,EnAir={},T3ArtC=0}
local zone={Subteam={[1]=state}}
M28Map={bIsCampaignMap=false,subrefPlateauLandZones='M28PlateauLandZones',subrefLZTeamData='Subteam',subrefiIneffectiveArtiShotCount='T3ArtC',
 refiEnemyAirToGroundThreat='EnA2GT',reftLZEnemyAirUnits='EnAir',tAllPlateaus={[1]={M28PlateauLandZones={[1]=zone}}}}
M28Map.GetClosestPlateauOrZeroAndZoneToPosition=function()return 1,1 end
ScenarioInfo={Options={Victory='sandbox',Share='FullShare'}}
reftiTimeOfLastShieldCheck='M28LLShC' reftbLastShieldCheckResult='M28LLScB'
local brain={NemesisAI=true,M28Team=1}
function brain:GetArmyIndex()return 1 end
local enemyBrain={GetArmyIndex=function()return 2 end}
local world={}
function brain:GetUnitsAroundPoint(category,p,r,alliance)
 local out={}
 for _,u in world do
  if (alliance=='Enemy' and u.enemy or alliance=='Ally' and not u.enemy) and EntityCategoryContains(category,u.UnitId) and dist(p,u.pos)<=r then table.insert(out,u) end
 end
 return out
end
function enemyBrain:GetUnitsAroundPoint(c,p,r,a)return brain:GetUnitsAroundPoint(c,p,r,'Enemy') end
function brain:GetListOfUnits()return {} end
M28Team.tTeamData[1].M28TeamFriendlyM28Brains={brain}
local function unit(id,cost,cats)
 local u={UnitId=id,enemy=true,visible=true,pos={0,0,0},health=1000,maxHealth=1000,fraction=1,M28LLShC={},M28LLScB={},M28BuildShieldsCoveringUnit={}}
 bp[id]={CategoriesHash=cats,Economy={BuildCostMass=cost},Physics={SkirtSizeX=2,SkirtSizeZ=2}}
 function u:GetBlip()local parent=self return {IsSeenNow=function()return parent.visible end,IsKnownFake=function()return parent.fake end,IsMaybeDead=function()return false end} end
 function u:BeenDestroyed()readable(self)return self.Dead end
 function u:GetArmy()readable(self)return self.enemy and 2 or 1 end
 function u:GetAIBrain()readable(self)return self.enemy and enemyBrain or brain end
 function u:GetPosition()readable(self)return self.pos end
 function u:GetBlueprint()readable(self)return bp[self.UnitId] end
 function u:GetFractionComplete()readable(self)return self.fraction end
 function u:GetHealth()readable(self)return self.health end
 function u:GetMaxHealth()readable(self)return self.maxHealth end
 function u:IsUnitState(s)readable(self)return s=='Moving' and self.moving end
 return u
end
'''
code += native + '\nlocal inherited=GetDamageFromBomb\n'
intel = (root/'lua/AI/NemesisIntel.lua').read_text()
code += '\nlocal Intel=(function()\n'+intel+'\nreturn {Visible=Visible} end)()\n'
code += '\nlocal Blast=(function()\n'+module.read_text()+'\nreturn {Bind=Bind} end)()\n'
code += "\nfunction import(path) if string.find(path,'NemesisIntel',1,true) then return Intel end return Blast end\n"
prefix = hook[:hook.index('\n\ndo\n    local LandOwner')]
code += prefix
code += r'''
local visible=unit('factory',900,{STRUCTURE=true,FACTORY=true,TECH2=true})
world={visible}
local function score(fn,damage,size,multi,mobile,arty,shield,cumulative,specialFactor,special,gunship)
 return fn(brain,{0,0,0},30,damage,2,2.5,cumulative,size,multi,mobile,arty,shield,false,specialFactor,special,nil,nil,gunship)
end
for _,damage in {500,2500,12000,30000} do
 for _,size in {1,0.25} do
  visible.M28LLShC={} visible.M28LLScB={}
  local expected=score(inherited,damage,size,0.2,0.4,false,0.25,false)
  visible.M28LLShC={} visible.M28LLScB={}
  check(score(GetDamageFromBomb,damage,size,0.2,0.4,false,0.25,false)==expected,'visible structure native arithmetic parity')
 end
end
local hidden=unit('hidden',9000,{STRUCTURE=true,FACTORY=true,TECH3=true}) hidden.visible=false
world={hidden} reads=0
local ok,value=pcall(score,GetDamageFromBomb,30000)
check(ok and value==0 and reads==0,'hidden direct-query enemy never read or valued')
world={visible,hidden} reads=0
ok,value=pcall(score,GetDamageFromBomb,30000)
check(ok and value==900 and reads==0,'hidden neighboring enemy cannot increase visible target score')

-- Count the actual brain calls, including a shield search for each scored
-- victim if the batch path regresses. No ally penalty in this fixture.
do
 local query,queries=brain.GetUnitsAroundPoint,0
 function brain:GetUnitsAroundPoint(...)
  queries=queries+1
  return query(self,unpack(arg))
 end
 local blocks={}
 for i=1,96 do
  local u=unit('block',100,{STRUCTURE=true,TECH2=true})
  u.pos={math.mod(i,9)-4,0,math.mod(i,7)-3}
  blocks[i]=u
 end
 world=blocks
 local function value(x,shieldFactor,cumulative)
  return GetDamageFromBomb(brain,{x,0,0},12,2500,nil,nil,cumulative,nil,nil,nil,nil,shieldFactor)
 end
 for x=-4,4 do check(value(x)==9600,'dense unshielded arithmetic') end
 print('Nine dense blast scores, spatial queries',queries)
 check(queries==18,'one target query and one shield search per dense blast')
 -- The combined search area contains this very large shield. It must
 -- still pass the original 46-unit search around each individual victim.
 local dome=unit('dome',500,{STRUCTURE=true,SHIELD=true})
 bp.dome.Defense={Shield={ShieldSize=120}}
 dome.MyShield={health=5000,max=5000} dome.pos={46,0,0}
 world={blocks[1],blocks[2],blocks[3],blocks[4],dome}
 for i=1,4 do blocks[i].pos={1-i,0,0} end
 check(value(0,0)==300,'per-target range cutoff, including the 46 boundary')
 blocks[4].M28BuildShieldsCoveringUnit={dome}
 check(value(0,0)==200,'recorded larger dome beyond local search')
 dome.visible=false reads=0
 check(value(0,0)==400 and reads==0,'no hidden shield read or stale coverage after sight loss')
 dome.visible=true dome.pos={42,0,0} dome.MyShield.health=1200
 check(value(0,0,true)==400,'deduplicate recorded and nearby coverage')
 local second=unit('secondDome',500,{MOBILE=true,LAND=true,SHIELD=true})
 bp.secondDome.Defense=bp.dome.Defense
 second.MyShield={health=1200,max=5000} second.pos={40,0,0}
 world[6]=second
 check(value(0,0,true)==0 and value(0,0,false)==400,'mobile and fixed cumulative shield semantics')
 second.MyShield.health=0
 check(value(0,0,true)==400,'dropped shield charge refreshed between decisions')
 brain.GetUnitsAroundPoint=query
 world={visible}
end
-- A recorded shield handle is evidence to inspect visibility, not its charge.
local shield=unit('shield',500,{STRUCTURE=true,SHIELD=true,TECH2=true})
bp.shield.Defense={Shield={ShieldSize=30}}
shield.MyShield={health=10000,max=10000} shield.visible=false visible.M28BuildShieldsCoveringUnit={shield}
world={visible,shield} visible.M28LLShC={} visible.M28LLScB={} reads=0
ok,value=pcall(score,GetDamageFromBomb,2500)
check(ok and value>0 and reads==0,'hidden shield coverage cannot leak current charge')
shield.visible=true visible.M28LLShC={} visible.M28LLScB={}
local expected=score(inherited,2500,nil,nil,nil,false,0.25,true)
visible.M28LLShC={} visible.M28LLScB={}
check(score(GetDamageFromBomb,2500,nil,nil,nil,false,0.25,true)==expected,'visible cumulative shield native parity')
shield.MyShield=nil visible.M28LLShC={} visible.M28LLScB={}
check(pcall(score,GetDamageFromBomb,2500),'missing visible shield object is safe')
visible.M28BuildShieldsCoveringUnit={} world={visible}

local mobile=unit('tank',600,{MOBILE=true,LAND=true,DIRECTFIRE=true,TECH2=true})
for _,moving in {false,true} do
 for _,distance in {0,27} do
  mobile.moving=moving mobile.pos={distance,0,0} world={mobile}
  check(score(GetDamageFromBomb,2500,nil,nil,0.6)==score(inherited,2500,nil,nil,0.6),'mobile motion/edge native arithmetic parity')
 end
end
local ally=unit('ally',600,{STRUCTURE=true,FACTORY=true}) ally.enemy=false
world={visible,ally}
check(score(GetDamageFromBomb,12000)==score(inherited,12000),'friendly fire deduction preserved')
ally.UnitId='allyACU' bp.allyACU={CategoriesHash={COMMAND=true},Economy={BuildCostMass=18000},Physics={SkirtSizeX=2,SkirtSizeZ=2}}
check(score(GetDamageFromBomb,12000)==score(inherited,12000),'commander friendly fire penalty preserved')

local gunship=unit('gunship',500,{AIR=true,MOBILE=true,GROUNDATTACK=true}) gunship.visible=false
state.EnAir={gunship} world={visible} reads=0
ok,value=pcall(score,GetDamageFromBomb,30000,nil,nil,nil,false,nil,false,nil,nil,0.5)
check(ok and value==900 and reads==0,'hidden optional gunship never queried or valued')
state.EnAir={}
visible.visible=true world={visible}
brain.NemesisAI=false
check(score(GetDamageFromBomb,2500)==score(inherited,2500),'non-Nemesis retains inherited scorer')
brain.NemesisAI=true brain.Human=true
check(score(GetDamageFromBomb,2500)==score(inherited,2500),'human AUTO retains inherited scorer')
brain.Human=nil M28Map.bIsCampaignMap=true
check(score(GetDamageFromBomb,2500)==score(inherited,2500),'scripted campaign retains inherited scorer')
M28Map.bIsCampaignMap=false
'''
quoted='"'+hook.replace('\\','\\\\').replace('"','\\"').replace('\n','\\n').replace('\r','\\r')+'"'
code += r'''
world={visible,shield} visible.M28BuildShieldsCoveringUnit={shield} shield.visible=false reads=0
check(not NemesisShielded(brain,visible,0) and reads==0,'exported shield helper ignores hidden generator health')
shield.visible=true shield.MyShield={health=5000,max=5000}
check(NemesisShielded(brain,visible,0),'exported shield helper recognizes live visible dome')
shield.MyShield=nil
check(not NemesisShielded(brain,visible,0),'exported shield helper tolerates absent shield object')
visible.visible=false reads=0
check(not NemesisShielded(brain,visible,0) and reads==0,'exported shield helper never inspects hidden target')
visible.visible=true
-- Execute every actual hook layer with spy callees: nil holes must survive
-- the full production path, including the last optional gunship argument.
local captured
GetDamageFromBomb=function(...)captured=arg return 556 end
function import(path)
 if string.find(path,'NemesisIntel',1,true) then return Intel end
 if string.find(path,'NemesisBlast',1,true) then return {Bind=function()
  return function(...)captured=arg return 987 end,function()return false end
 end} end
 return {LandOwner=function()return nil end,Active=function()return false end}
end
assert(loadstring('''+quoted+r'''))()
local point={0,0,0}
local marker=categories.STRUCTURE
local result=GetDamageFromBomb(brain,point,30,30000,2,2.5,nil,nil,nil,nil,false,nil,true,0.7,marker,nil,nil,0.55)
check(result==987 and captured.n==18 and captured[1]==brain and captured[2]==point and captured[7]==nil
 and captured[13]==false and captured[14]==0.7 and captured[15]==marker and captured[18]==0.55,
 'all production layers forward eighteen nil-holed arguments to fair scorer')
brain.NemesisAI=false
result=GetDamageFromBomb(brain,point,30,30000,2,2.5,nil,nil,nil,nil,false,nil,true,0.7,marker,nil,nil,0.55)
check(result==556 and captured.n==18 and captured[13]==true and captured[15]==marker and captured[18]==0.55,
 'all production layers preserve non-Nemesis nil-holed inherited arguments')
print('Blast checks:',checks,'failures:',failures)
assert(failures==0,'blast visibility regressions')
'''
result = subprocess.run([os.environ['VM'],'/dev/stdin'],input=code,text=True,capture_output=True)
print(result.stdout,end='')
print(result.stderr,end='',file=sys.stderr)
raise SystemExit(result.returncode)
