import sys,os,subprocess
from pathlib import Path
mod=Path(sys.argv[1])
a=(mod/'hook/mods/m28-variant/lua/AI/M28Events.lua').read_text()
body=a[a.index('    local function BatteryOpening'):a.index('    local death = OnKilled',a.index('    local function BatteryOpening'))]
assert body in (mod/'lua/AI/M28Events.lua').read_text()
setup=r"""
local data={}
local b={NemesisAI=true,M28Team=1}
function b:IsDefeated()return false end
function b:GetArmyIndex()return 1 end
function LandOwner() return b end
M28UnitInfo={IsUnitValid=function(s)return true end,refCategoryFixedT3Arti=10}
M28Team={tTeamData={data}}
M28Map={} M28Overseer={}
categories={STRUCTURE=3,WALL=1}
local active=true
function import(path)return {Active=function()return active end}end
function GetGameTimeSeconds()return 18 end
function IsEnemy(a,b)return a~=b end
function EntityCategoryContains(c,id)return true end
local gun={UnitId='artillery',GetAIBrain=function()return b end}
local blip={IsSeenNow=function(self,index)return self.shown end,IsKnownFake=function(self,index)return self.fake end}
local u={UnitId='industrial',GetBlip=function()return blip end}
setmetatable(u,{__index=function(_,k)error('hidden target read '..k)end})
"""
cases=r"""
BatteryOpening(u,gun) assert(not data.NemesisSalvo)
blip.shown=true blip.fake=true BatteryOpening(u,gun) assert(not data.NemesisSalvo)
blip.fake=false active=false BatteryOpening(u,gun) assert(not data.NemesisSalvo)
active=true setmetatable(u,nil)
function u:BeenDestroyed()return false end
function u:GetAIBrain()return {GetArmyIndex=function()return 2 end}end
function u:GetFractionComplete()return 1 end
function u:GetPosition()return {42,0,5}end
function u:GetBlueprint()return {CategoriesHash={},Economy={BuildCostMass=350}}end
BatteryOpening(u,gun) assert(data.NemesisSalvo.point[1]==42 and data.NemesisSalvo.expires==63)
print('Passed',4,'artillery sight checks')
"""
subprocess.run([os.environ['VM'],'/dev/stdin'],input=setup+body+cases,text=True,check=True)
