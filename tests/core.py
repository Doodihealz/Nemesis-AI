"""Use the actual compiled-policy sources under FA's Lua interpreter."""
import os,subprocess,sys
from pathlib import Path
mod=Path(sys.argv[1])
hook=mod/'hook/mods/m28-variant/lua/AI'
strategy="function import(path) return {Visible=function() error('unexpected contact') end} end\n"+(mod/'lua/AI/NemesisStrategy.lua').read_text()
unit=(mod/'hook/lua/sim/Unit.lua').read_text().split('--REVISED HOOKS')[1]
team=(hook/'M28Team.lua').read_text()
def check(name,code):
    p=subprocess.run([os.environ['VM'],'/dev/stdin'],input=code,text=True,capture_output=True)
    print(name, 'PASS' if not p.returncode else 'FAIL '+(p.stdout+p.stderr)[:240])
    return p.returncode
bad=0
bad+=check('owner',strategy+"""
local dead={NemesisAI=true,IsDefeated=function()return true end}
local survivor={NemesisAI=true}
local d={active={dead,survivor}}
local t={tTeamData={d},subreftoFriendlyActiveM28Brains='active',subreftoFriendlyHumanAndAIBrains='all'}
local function pick()return LandOwner(1,t,{},{}) end
assert(pick()==survivor,'stale owner')
d.all={dead,survivor,{Human=true}} assert(not pick())
d.all=nil d.active={survivor,{M28AI=true}} assert(not pick())
d.active={dead,survivor} survivor.M28IsDefeated=true assert(not pick())
survivor.M28IsDefeated=nil d.active={dead,nil,survivor} assert(pick()==survivor)
d.all={survivor,nil,{Human=true}} assert(not pick(),'sparse mixed team')
d.all=nil survivor.NemesisRetired=true assert(not pick(),'retired owner')
d.active=nil assert(not pick())
""")
bad+=check('silo guard',"""
local calls=0
local M28OldUnit={OnSiloBuildEnd=function(self,w) assert(w==9) calls=calls+1 end}
local M28Events={OnMissileBuilt=function() calls=calls+10 end}
local t={
"""+unit[unit.index('        OnSiloBuildEnd ='):unit.index('        OnStartBuild =')]+"""
}
t.OnSiloBuildEnd({},9)
assert(calls==11,'lost engine callback')
M28OldUnit.OnSiloBuildEnd=nil M28OldUnit.OnMissileBuilt=true
t.OnSiloBuildEnd({},9) assert(calls==21)
""")
for data,value in [('{EnergyShare=0.15}',25),('{EnergyShare="bad"}',23),('false',23),('nil',23),('{EnergyShare=-1}',23)]:
    bad+=check('optional '+data,strategy+"""
local sample={Wreckage={ResourceVampirismMass=0.23},CategoriesHash={}}
__blueprints={uel0101={},ual0101=sample}
__active_mods={{uid='c6f2b87e-9421-4f75-a691-3e90c82f1715',location='/mods/moved',version=2}}
function DiskGetFileInfo(f) return f=='/mods/moved/lua/config.lua' end
function import(f) assert(f=='/mods/moved/lua/config.lua') return """+data+""" end
local target={GetBlueprint=function()return sample end,GetFractionComplete=function()return 1 end,
 GetTotalResourceCosts=function()return 100, 1333.33333333 end}
assert(Vampirism() and Active(),'missing alias')
assert(math.abs(Reward(target)-"""+str(value)+""")<0.001)
sample.Wreckage.ResourceVampirismMass='bad' assert(Reward(target)==0)
""")
bad+=check('donations',"""
local function brain(m,e)
    local b={MASS=m,ENERGY=e,M28AI=true,M28Team=1}
    function b:GetEconomyStored(k)return self[k] end
    function b:GetArmyStat(stat) return {Value=100} end
    function b:TakeResource(k,n) local removed=math.min(n,self[k]) self[k]=self[k]-removed return removed end
    function b:GiveResource(k,n) self[k]=self[k]+n assert(self[k]<=100) end
    return b
end
local donor,full,low,other,gone=brain(100,70),brain(100,100),brain(10,90),brain(85,40),brain(0,0)
donor.NemesisAI=true donor.M28IsDefeated=true gone.M28IsDefeated=true
local tTeamData={{all={donor,gone,full,low,other}}}
local subreftoFriendlyHumanAndAIBrains='all'
local ScenarioInfo={Options={M28Teammate=1}}
local function GiveAllResourcesToAllies() return 'stock' end
function GetGameTick()return 1 end
"""+team[team.index('-- Defeat settlement'):]+"""
GiveAllResourcesToAllies(donor)
assert(donor.MASS==0 and donor.ENERGY==0 and full.ENERGY==100 and gone.MASS==0)
assert(low.MASS+other.MASS==195 and low.ENERGY+other.ENERGY==200)
GiveAllResourcesToAllies(donor) assert(low.MASS+other.MASS==195)
assert(GiveAllResourcesToAllies(full)=='stock')
donor.M28IsDefeated=false donor.MASS=60 GiveAllResourcesToAllies(donor) assert(donor.MASS==60)
""")
sys.exit(int(bad!=0))
