"""Exercise the Nemesis boolean-target guard before M28 touches orders."""
import os
from pathlib import Path
import subprocess
import sys

root = Path(sys.argv[1])
source = (root / 'hook/mods/m28-variant/lua/AI/M28Orders.lua').read_text()
start = source.index('    local attack=IssueTrackedAttack')
end = source.index('\n    local attackMove=', start)
wrapper = source[start:end]
code = r'''
local calls, last = 0, nil
function IssueTrackedAttack(unit, target, queue, desc, override)
    calls = calls + 1
    last = {unit, target, queue, desc, override}
    return 'stock-result'
end
M28UnitInfo = {IsUnitValid=function(t) return type(t)=='table' and t.entity end}
bDontConsiderCombinedArmy = true
local brain = {NemesisAI=true}
local unit = {UnitId='tank', M28Active=true}
function unit:GetAIBrain() return brain end
''' + wrapper + r'''
local function check(v, message) assert(v, message) end
for _, target in ipairs({false,true}) do
    for _, queue in ipairs({false,true}) do
        for _, override in ipairs({false,true}) do
            check(IssueTrackedAttack(unit,target,queue,'KMnA1',override)==nil, 'boolean result')
        end
    end
end
check(calls==0, 'invalid target must not reach stock and mutate its queue')
local entity = {entity=true}
local position = {1,2,3}
for _, target in ipairs({entity,position}) do
    check(IssueTrackedAttack(unit,target,true,'valid',true)=='stock-result', 'valid result')
    check(last[1]==unit and last[2]==target and last[3]==true and last[4]=='valid' and last[5]==true, 'valid arguments')
end
for _, flag in ipairs({'Human','M28Easy'}) do
    brain[flag]=true
    check(IssueTrackedAttack(unit,false,false,'player',false)=='stock-result', flag)
    brain[flag]=nil
end
brain.NemesisAI=false
check(IssueTrackedAttack(unit,false,false,'M28',false)=='stock-result', 'other AI')
brain.NemesisAI=true
bDontConsiderCombinedArmy=false unit.M28Active=false
check(IssueTrackedAttack(unit,false,false,'inactive',false)=='stock-result', 'inactive combined army')
print('Invalid attack target guard PASS')
'''
result = subprocess.run([os.environ['VM'], '/dev/stdin'], input=code, text=True,
                        capture_output=True, timeout=20)
if result.returncode:
    sys.exit(result.stdout + result.stderr)
print(result.stdout, end='')
