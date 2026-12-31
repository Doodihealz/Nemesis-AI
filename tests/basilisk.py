"""Exercise the actual Basilisk controller and sight gate in FA's Lua VM."""
import os
from pathlib import Path
import subprocess
import sys

mod = Path(sys.argv[1])
intel = (mod / 'lua/AI/NemesisIntel.lua').read_text()
controller = (mod / 'lua/AI/NemesisBasilisk.lua').read_text()
index = (mod / 'hook/lua/aibrains/index.lua').read_text()
assert index.count("import('/mods/nemesis-ai/lua/AI/NemesisBasilisk.lua').Start(self)") == 1
assert index.index('parent.OnCreateAI(self, planName)') < index.index('NemesisBasilisk.lua')
prefix = """
local checks=0
local function check(ok, message) assert(ok, message) checks=checks+1 end
function IsDestroyed(u) return u.destroyed or false end
function IsEnemy(a,b) return a~=b end
categories={LAND=1,NAVAL=2,STRUCTURE=4,brl0401=8}
"""
binding = """
local sight=Visible
function import(path)
    assert(path=='/mods/nemesis-ai/lua/AI/NemesisIntel.lua')
    return {Visible=sight}
end
"""
fixture = """
local queries=0
local b={NemesisAI=true,BrainType='AI',enemies={},allies={}}
function b:IsDefeated() return self.dead or false end
function b:GetArmyIndex() return 1 end
function b:GetUnitsAroundPoint(category,point,radius,side)
    queries=queries+1
    return side=='Enemy' and self.enemies or self.allies
end
function b:GetListOfUnits(category,built) assert(category==categories.brl0401 and not built) return self.units or {} end
function b:ForkThread(fn) self.worker=fn return {thread=true} end
local function enemy(x,z,visible)
    local u={point={x,0,z},seen=visible~=false,bp={CategoriesHash={LAND=true,DIRECTFIRE=true},Economy={BuildCostMass=200}}}
    function u:GetBlip(army)
        return {IsSeenNow=function()return self.seen end,IsKnownFake=function()return self.fake end,
            IsOnRadar=function()return self.radar end,IsMaybeDead=function()return false end}
    end
    function u:BeenDestroyed() return self.destroyed or false end
    function u:GetPosition() assert(self.seen,'hidden position read') return self.point end
    function u:GetBlueprint() assert(self.seen,'hidden blueprint read') return self.bp end
    function u:GetArmy() assert(self.seen,'hidden army read') return 2 end
    return u
end
local function unit()
    local u={UnitId='brl0401',brain=b,health=100,mode=false,changes=0,point={0,0,0},vx=0,vz=0}
    function u:GetAIBrain()return self.brain end
    function u:GetFractionComplete()return self.fraction or 1 end
    function u:GetScriptBit(bit) assert(bit=='RULEUTC_WeaponToggle') return self.mode end
    function u:SetScriptBit(bit,on) assert(bit=='RULEUTC_WeaponToggle') self.mode=on self.changes=self.changes+1 end
    function u:IsUnitState(state)return self.attached and state=='Attached' or false end
    function u:GetHealth()return self.health end
    function u:GetMaxHealth()return 100 end
    function u:GetVelocity()return self.vx,0,self.vz end
    function u:GetPosition()return self.point end
    function u:GetCommandQueue()error('order ownership stolen')end
    return u
end
local function cluster(x)
    b.enemies={enemy(x,0),enemy(x+4,3),enemy(x-4,-3)}
    b.allies={}
end
local function deploy(u,t)
    local _,changed=Review(b,u,t)
    check(not changed and not u.mode,'first sight does not deploy')
    _,changed=Review(b,u,t+3)
    check(changed and u.mode,'confirmed long-range cluster deploys')
end
cluster(120)
local u=unit()
deploy(u,0)
Review(b,u,6) check(u.changes==1,'no repeated toggle')
u.health=30
local reason,changed=Review(b,u,8)
check(not changed and u.mode and reason=='animation lock','emergency respects transform lock')
reason,changed=Review(b,u,15)
check(changed and not u.mode and reason=='withdraw','low hull restores full speed')
u.health=100
Review(b,u,18) Review(b,u,27)
check(u.mode and u.changes==3,'re-entry waits for lock')

local ally={GetPosition=function()return {125,0,0}end}
b.allies={ally}
reason,changed=Review(b,u,39)
check(changed and not u.mode and reason=='friendly splash','allied splash exits siege')
b.allies={} cluster(120)
b.enemies[4]=enemy(150,0)
b.allies={{GetPosition=function()return {152,0,0}end}}
u=unit() Review(b,u,0) Review(b,u,3)
check(not u.mode,'protect ally near alternative autonomous victim')
b.enemies[4].bp.CategoriesHash={WALL=true,STRUCTURE=true}
u=unit() Review(b,u,0) Review(b,u,3)
check(not u.mode,'walls are also considered for autonomous splash safety')

cluster(120) u=unit()
u.vx=-0.3
Review(b,u,0) Review(b,u,3)
check(not u.mode,'retreat velocity retains full speed')
u.vx=0 deploy(u,12) u.vx=-0.3
reason,changed=Review(b,u,27)
check(changed and not u.mode and reason=='moving away','retreat velocity exits siege without grace')
u.vx=0 u.M28UnitTimeLstRetr=3
Review(b,u,4) Review(b,u,7)
check(not u.mode,'manager retreat suppresses deployment')
u.M28UnitTimeLstRetr=nil u.M28UnitSpecialMicroActive=true
Review(b,u,20) Review(b,u,23)
check(not u.mode,'special micro retains mode authority')
u.M28UnitSpecialMicroActive=nil u.attached=true
Review(b,u,25) Review(b,u,28)
check(not u.mode,'transport does not deploy')

cluster(120) u=unit()
b.enemies[4]=enemy(50,0)
Review(b,u,0) Review(b,u,3)
check(not u.mode,'close direct threat takes precedence over cluster')
cluster(70) u=unit() Review(b,u,0) Review(b,u,3)
check(not u.mode,'assault range does not justify slow siege')
cluster(175) u=unit() Review(b,u,0) Review(b,u,3)
check(not u.mode,'range boundary has firing margin')
cluster(150) u=unit() u.vx=0.22 Review(b,u,0) Review(b,u,3)
check(not u.mode,'assault keeps its speed on a clear approach')
u.vx=0 Review(b,u,6) u.point={7,0,0} Review(b,u,9)
check(not u.mode,'pauses on turns do not count as a standoff')
deploy(u,12)
u.vx=0.055 Review(b,u,29)
check(not u.mode,'moving siege returns to assault after transform')
cluster(120) b.enemies[3]=nil u=unit() Review(b,u,0) Review(b,u,3)
check(not u.mode,'pair alone is insufficient')
cluster(120) for _,e in b.enemies do e.bp.Economy.BuildCostMass=50 end
u=unit() Review(b,u,0) Review(b,u,3)
check(not u.mode,'trivial cluster does not sacrifice assault')

cluster(120)
for i=1,220 do table.insert(b.enemies,enemy(120,0,false)) end
u=unit() deploy(u,0)
check(u.mode,'hidden handles do not affect saturation or inspect live properties')
cluster(120) local hidden=enemy(120,0,false) hidden.radar=true table.insert(b.enemies,hidden)
u=unit() reason=Review(b,u,0) Review(b,u,3)
check(not u.mode and reason=='unconfirmed target','radar contact cannot authorize unsafe auto artillery')
cluster(120) hidden=enemy(50,0,true) hidden.fake=true table.insert(b.enemies,hidden)
u=unit() deploy(u,0)
check(u.mode,'known fake is not a close threat')

cluster(120) u=unit()
u.AnimationManipulator={GetAnimationDuration=function()return 25 end}
deploy(u,0) u.health=20
Review(b,u,16) check(u.mode,'actual long animation extends lock beyond dwell')
Review(b,u,29) check(not u.mode,'long animation eventually releases emergency exit')

cluster(120) u=unit() deploy(u,0)
u.mode=false Review(b,u,20) Review(b,u,23)
check(not u.mode,'external transform receives its own lock')
Review(b,u,32) check(u.mode,'external transform lock is bounded')

cluster(120) u=unit()
b.Human=true local before=queries Review(b,u,0) Review(b,u,3)
check(not u.NemesisBasiliskMode and queries==before,'human AUTO never touched')
b.Human=false b.NemesisAI=false Review(b,u,0)
check(not u.NemesisBasiliskMode,'ordinary M28 never touched')
b.NemesisAI=true u.brain={} Review(b,u,0)
check(not u.NemesisBasiliskMode,'foreign ownership never touched')
u.brain=b u.fraction=0.5 Review(b,u,0)
check(not u.NemesisBasiliskMode,'unfinished units never transformed')
u.fraction=1 b.dead=true Review(b,u,0)
check(not u.NemesisBasiliskMode,'defeated brains never act') b.dead=false

__blueprints={brl0401={}} __active_mods={}
check(not Start(b) and not b.worker,'BlackOps absent creates no worker')
__active_mods={{uid='9e8ea941-c306-aaaf-b367-u00000026000'}}
check(Start(b) and b.worker and b.NemesisBasiliskThread,'BlackOps starts a brain-owned worker')
check(not Start(b),'worker starts once')
local reviewed={}
Review=function(brain,unit,now)table.insert(reviewed,unit)end
b.units={} for i=1,20 do b.units[i]=i end
function GetGameTimeSeconds()return 10 end
function WaitSeconds(n)coroutine.yield(n)end
local co=coroutine.create(function()b.worker(b)end)
local ok,wait=coroutine.resume(co)
check(ok and wait==3 and table.getn(reviewed)==8 and reviewed[1]==1,'worker limits single beat')
coroutine.resume(co) coroutine.resume(co)
check(table.getn(reviewed)==20 and reviewed[20]==20,'rotation visits later units')
b.dead=true coroutine.resume(co)
check(coroutine.status(co)=='dead' and not b.NemesisBasiliskThread,'worker terminates with brain')
print('PASS Basilisk',checks)
"""
result = subprocess.run([os.environ['VM'], '/dev/stdin'],
                        input=prefix+intel+binding+controller+fixture,
                        text=True, capture_output=True, timeout=20)
print(result.stdout, end='')
if result.returncode:
    print(result.stderr, file=sys.stderr)
sys.exit(result.returncode)
