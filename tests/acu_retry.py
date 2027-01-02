"""Exercise actual T3 cancellation policy in FA Lua; no engine simulation."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys

root = Path(sys.argv[1])
fields = {
    'started': ('M28UnitInfo', 'refsLastEnhancementStarted'),
    'cancelled': ('M28UnitInfo', 'refiTimeLastCanceledUpgrade'),
    'orders': ('M28Orders', 'reftiLastOrders'),
    'kind': ('M28Orders', 'subrefiOrderType'),
    'blueprint': ('M28Orders', 'subrefsOrderBlueprint'),
    'enhancement': ('M28Orders', 'refiOrderEnhancement'),
    'mass': ('M28Economy', 'refiGrossMassBaseIncome'),
    'power': ('M28Economy', 'refiGrossEnergyBaseIncome'),
    'run': ('M28ACU', 'refiTimeLastWantedToRun'),
}
constants = {}
for alias, (module, name) in fields.items():
    text = (root / 'lua/AI' / (module + '.lua')).read_text()
    found = re.search(r'^\s*' + re.escape(name) + r"\s*=\s*('[^']*'|[0-9]+)\s*(?:--[^\n]*)?$", text, re.MULTILINE)
    assert found, (module, name)
    value = found[1]
    constants[alias] = value[1:-1] if value.startswith("'") else int(value)
bindings = 'local K={' + ','.join(key + '=' + json.dumps(value) for key, value in constants.items()) + '}\n'
checked = 0
for prefix in ('lua/AI', 'hook/mods/m28-variant/lua/AI'):
    source = (root / prefix / 'M28ACU.lua').read_text()
    marker = '    local function holdCancelledTech3('
    assert marker in source, 'Missing T3 cancellation policy in ' + prefix
    helper = source[source.index(marker):source.index('    -- Check the actual slot.')]
    engineer = source[source.index('    local function upgrade(brain, acu, now)'):source.index('    local function helpIndustry(')]
    selector = source[source.index('    local wanted = GetACUUpgradeWanted'):source.index('    local snipe = IsTargetSuitableSnipeTarget')]
    code = bindings + r'''
local now, candidate, ignore, issued = 500, 'T3Engineering', true, 0
local brain = {NemesisAI=true, [K.mass]=100, [K.power]=1000}
function brain:GetEconomyStored() return 100000 end
function brain:GetEconomyStoredRatio() return 1 end
local M28Map = {}
local categories = {COMMAND=1}
function EntityCategoryContains(_,id) return id ~= 'engineer' end
function GetGameTimeSeconds() return now end
local M28UnitInfo = {refsLastEnhancementStarted=K.started, refiTimeLastCanceledUpgrade=K.cancelled,
 GetUnitHealthPercent=function() return 1 end}
local M28Orders = {bDontConsiderCombinedArmy=true, reftiLastOrders=K.orders, subrefiOrderType=K.kind,
 subrefsOrderBlueprint=K.blueprint, refiOrderEnhancement=K.enhancement, NemesisHoldTech3=function() return false end,
 IssueTrackedEnhancement=function(_,id) assert(id=='T3Engineering') issued=issued+1 end}
local M28Economy = {refiGrossMassBaseIncome=K.mass,refiGrossEnergyBaseIncome=K.power}
local M28Conditions = {SafeToUpgradeUnit=function() return true end}
local equipment = {GetEnhancements=function()return {Back='AdvancedEngineering'}end,GetRestricted=function()return {}end}
local refiTimeLastWantedToRun = K.run
local function deferDistantGun() return false end
function GetACUUpgradeWanted() return candidate,ignore end
local acu = {UnitId='url0001', owner=brain, queue={}}
function acu:GetAIBrain() assert(not self.Dead) return self.owner end
function acu:HasEnhancement(id) return id=='AdvancedEngineering' or (id=='T3Engineering' and self.complete) end
function acu:IsUnitState(id) return self[id] end
function acu:IsPaused() return self.paused end
function acu:GetCommandQueue() return self.queue end
function acu:GetEntityId() return 1 end
function acu:GetBuildRate() return 10 end
function acu:GetBlueprint() return {Enhancements={T3Engineering={Slot='Back',Prerequisite='AdvancedEngineering',
 BuildTime=100,BuildCostMass=1000,BuildCostEnergy=10000}}} end
''' + helper + engineer + selector + r'''
local function poll(dt) now=now+(dt or 0) return holdCancelledTech3(acu,'T3Engineering') end
local function begin()
 acu[K.started]='T3Engineering' acu.Upgrading=true acu.Enhancing=true
 acu[K.orders]={{[K.kind]=K.enhancement,[K.blueprint]='T3Engineering'}} acu.queue={{commandType=21}}
 assert(poll(),'active T3 must not be selected again')
end
local function interrupt()
 acu.Upgrading=false acu.Enhancing=false acu[K.orders]={{[K.kind]=1}} acu.queue={{commandType=10}}
 assert(poll(),'resolution window must block immediate retry')
 assert(poll(1),'one-second gap') assert(poll(1),'confirmed interruption')
end
assert(not poll(),'fresh ACU must be unaffected')
local id,free=GetACUUpgradeWanted(acu) assert(id=='T3Engineering' and free,'priority T3 before cancellation')
assert(upgrade(brain,acu,now) and issued==1,'valid engineering upgrade')
-- A rejected/queued request alone is never proof that work started.
acu[K.started]='T3Engineering' acu[K.orders]={{[K.kind]=K.enhancement,[K.blueprint]='T3Engineering'}}
assert(not poll(4) and not acu.NemesisT3Retry,'no actual start')
begin()
acu.Upgrading=false acu.Enhancing=false
assert(poll(1) and poll(3) and not acu.NemesisT3Retry.lastCancel,'queued resolution')
acu.queue={} acu.paused=true
assert(poll(10) and not acu.NemesisT3Retry.lastCancel,'paused work is not cancelled')
acu.paused=false begin() interrupt()
local firstCancel=now
assert(acu.NemesisT3Retry.retryUntil==now+60,'first retry delay')
assert(GetACUUpgradeWanted(acu)==nil,'priority override must not restart cancelled T3')
assert(not upgrade(brain,acu,now),'engineering path must share retry gate')
for _,other in {'HeatSink','Shield','ResourceAllocation','AdvancedEngineering','LeftPod','RightPod'} do
 candidate=other id,free=GetACUUpgradeWanted(acu) assert(id==other and free,'unrelated enhancement')
end
candidate='T3Engineering'
assert(poll(59),'cooldown still active') assert(not poll(1),'retry becomes legal after 60s')
begin() interrupt()
assert(acu.NemesisT3Retry.retryUntil==now+120,'repeated retry delay')
assert(poll(119) and not poll(1),'repeated delay finite')
assert(upgrade(brain,acu,now) and issued==2,'engineering retry can proceed')
begin() interrupt() poll(301)
begin() interrupt()
assert(acu.NemesisT3Retry.retryUntil==now+60,'quiet interval resets repeated delay')
-- Completion during the state-resolution window must erase failure history.
poll(60) begin()
acu.Upgrading=false acu.Enhancing=false acu.queue={} acu[K.orders]={}
assert(poll()) acu.complete=true
assert(not poll(2) and not acu.NemesisT3Retry,'completion is not cancellation')
acu.complete=false begin()
acu[K.cancelled]=now acu.Upgrading=false acu.Enhancing=false
-- Native cancellation stamp is supporting evidence, never stale ID alone.
assert(poll() and poll(2),'native cancellation while tracked command lingers')
acu.NemesisT3Retry=nil acu[K.started]='HeatSink' acu[K.cancelled]=now
acu[K.orders]={} acu.queue={}
assert(not poll() and not acu.NemesisT3Retry,'non-T3 cancellation must not inherit stale history')
for _,flag in {'Human','M28Easy','NemesisFallback'} do
 begin() brain[flag]=true assert(not poll() and not acu.NemesisT3Retry,flag)
 brain[flag]=nil acu.Upgrading=false acu.Enhancing=false
end
begin() brain.NemesisAI=false assert(not poll(),'other army') brain.NemesisAI=true
begin() M28Orders.bDontConsiderCombinedArmy=false assert(not poll(),'inactive combined army')
M28Orders.bDontConsiderCombinedArmy=true
begin() M28Map.bIsCampaignMap=true assert(not poll(),'campaign') M28Map.bIsCampaignMap=false
begin() acu.owner={NemesisAI=true}
acu.Upgrading=false acu.Enhancing=false acu.queue={} acu[K.orders]={}
assert(not poll() and not acu.NemesisT3Retry,'ownership change') acu.owner=brain
acu.Dead=true assert(not poll(),'dead unit must not be queried') acu.Dead=false
acu.UnitId='engineer' assert(not poll(),'non-commander')
'''
    result = subprocess.run([os.environ['VM'], '/dev/stdin'], input=code,
                            text=True, capture_output=True, timeout=20)
    if result.returncode:
        sys.exit(result.stdout + result.stderr)
    print('T3 cancellation retry', prefix, 'PASS')
    checked += 1
assert checked == 2, 'Both emitted T3 cancellation policies must be tested'
