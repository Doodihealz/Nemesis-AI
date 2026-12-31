"""Check command ownership and local weapon envelopes in both FA Lua layouts."""
import os
from pathlib import Path
import subprocess
import sys

mod = Path(sys.argv[1])
for layout in (mod/'lua/AI', mod/'hook/mods/m28-variant/lua/AI'):
    source = (layout/'M28Land.lua').read_text()
    def extract(first, after):
        start = source.index('    local function accepted(cmd,target,point,impact,aim)')
        pos = source.index(first, source.rindex('    local reach = {}', 0, start))
        return source[pos:source.index(after, pos)]
    program = """
local count=0
M28Orders={bDontConsiderCombinedArmy=true,IssueTrackedClearCommands=function(u)count=count+1 end}
M28UnitInfo={refbSpecialMicroActive='M28UnitSpecialMicroActive',refiDFRange='M28UDFR'}
local function order(u)return u.first end
""" + extract('    local reach = {}', '    local function scan(brain,origin,now,old)') + extract(
    '    local function safe(front,p)', '    local function usable(brain,p)') + extract(
    '    local function accepted(cmd,target,point,impact,aim)', '    local function handle(front,u,now)') + """
local w={FireTargetLayerCapsTable={Land='Air'},MaxRadius=60,Damage=100}
local bp={Weapon={w,{Damage=900,MaxRadius=130,WeaponCategory='Death',FireTargetLayerCapsTable={Land='Land'}}}}
local unit={UnitId='aironly',GetBlueprint=function()return bp end}
assert(groundRange(unit)==0)
unit.UnitId='dualmode'
w.FireTargetLayerCapsTable.Land='Land|Air'
assert(groundRange(unit)==60)
unit.M28UDFR=70
assert(groundRange(unit)==70)
unit.UnitId='url0304'
w.RangeCategory='UWRC_IndirectFire'
w.MaxRadius=90
w.MinRadius=15
assert(cannon(unit).max==90 and cannon(unit).min==15)
unit.UnitId='brl0307'
w.RangeCategory='UWRC_DirectFire'
w.Label='MissileRack'
w.MaxRadius=70
w.MinRadius=nil
assert(cannon(unit).rocket and cannon(unit).min==10)
local f={danger={{p={0,0,0},r=65},{p={100,0,0},r=75}}}
assert(not safe(f,{64,0,0}) and not safe(f,{80,0,0}) and safe(f,{0,0,79}))
local p={20,0,30}
local move={commandType=2,x=20,z=30}
local shot={commandType=10,x=20,z=30}
local fixed={id=77}
local attack={commandType=10,targetId=77}
assert(accepted(move,fixed,p,nil,p) and accepted(attack,fixed,nil,nil,p))
assert(not accepted(shot,fixed,p,nil,p) and not accepted(shot,fixed,nil,nil,p))
assert(accepted(shot,{mobile=true},nil,nil,p) and accepted(shot,fixed,nil,p,p))
assert(not accepted(move,fixed,{23,0,30},nil,p))
assert(not accepted(attack,{id=9},nil,nil,p) and not accepted(nil,fixed,p,nil,p))
local u={first={},brain={},list={move},M28Active=true,GetAIBrain=function(self)return self.brain end,
    GetCommandQueue=function(self)return self.list end,BeenDestroyed=function()return false end}
local job={order=u.first,brain=u.brain,x=20,z=30,kind=2}
local function relinquish()
    u.NemesisBattery=job
    release(u)
    assert(not u.NemesisBattery)
end
assert(owns(u,job))
u.list[2]=shot
relinquish()
u.list={shot}
relinquish()
u.list={{commandType=2,x=18,z=30}}
relinquish()
u.list={move}
u.brain={}
relinquish()
u.brain=job.brain
u.first={}
relinquish()
u.first=job.order
u.M28UnitSpecialMicroActive=true
relinquish()
assert(count==0)
u.M28UnitSpecialMicroActive=false
relinquish()
assert(count==1)
u.NemesisPauseUntil=20
assert(not pause(u,15))
u.first=nil
assert(not pause(u,15))
u.list={}
assert(pause(u,15) and not pause(u,21))
print('PASS battery order handoff, firing limits and threat envelopes')
"""
    subprocess.run([os.environ['VM'], '/dev/stdin'], input=program, text=True, check=True, timeout=20)
