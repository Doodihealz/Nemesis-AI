"""Exercise emitted engineer transfer contracts in the FA VM, without a match."""
from pathlib import Path
import os
import subprocess
import sys

mod = Path(sys.argv[1])
setup = """
M28Map={subrefTEngineersTravelingHere='EUnitsTrav',subrefPlateauLandZones='M28PlateauLandZones',
    subrefLZTeamData='Subteam',subrefLZbCoreBase='ZCore',subrefbDangerousEnemiesInThisLZ='HasDangEnemy',
    subrefTBuildPowerByTechWanted='BPByTechW',subreftiBPWantedByAction='BPByAct',subrefMidpoint='Midpoint'}
M28UnitInfo={reftAssignedPlateauAndLandZoneByTeam='M28UnitPlateauAndZone',
    IsUnitValid=function(u)return u and not u.Dead end}
M28Land={reftiPlateauAndLZToMoveTo='M28LandPlatAndLZToMoveTo'}
M28Orders={reftiLastOrders='M28OrdersLastOrders',subrefiOrderType=1,
    refiOrderIssueMove=1,refiOrderIssueAggressiveMove=4}
M28Team,M28Overseer={},{}
refiAssignedAction='M28EngAssignedAction'
refActionBuildMex=1 refActionMoveToLandZone=57 refActionAttackMoveToLandZone=78
local now,calls,last,refused=100,0,nil,false
function GetGameTimeSeconds()return now end
local owner=true
function LandOwner()return owner end
local function unit(name)
    local u={name=name}
    function u:IsIdleState()return self.idle end
    function u:IsUnitState(s)return self[s] end
    return u
end
local function incoming(action,order)
    local u=unit('incoming')
    u.M28UnitPlateauAndZone={[1]={1,2}}
    u.M28LandPlatAndLZToMoveTo={1,1}
    u.M28EngAssignedAction=action or 57
    u.M28OrdersLastOrders={{order or 1}}
    return u
end
local function assign(action,tech,bp,extra,skipDemand,additive,priority,
        data,state,team,plateau,zone,available,assigned,water,faction,noAssist,spare)
    calls=calls+1 last={action=action,tech=tech,bp=bp,spare=spare}
    if refused then return end
    -- Consume whole workers in reverse tier order, as the FA allocator does.
    for tier=3,tech,-1 do
        while bp>0 and available[tier] and available[tier][1] do
            local u=table.remove(available[tier])
            bp=bp-5*tier
            table.insert(assigned,u)
            u.M28EngAssignedAction=action
            if action==57 or action==78 then u.M28LandPlatAndLZToMoveTo={plateau,extra} end
        end
    end
end
"""
cases = """
local state={}
local u=incoming()
state.EUnitsTrav={u}
assert(Counterflow(state,1,1,1,2),'live move')
u.M28EngAssignedAction=78 u.M28OrdersLastOrders={{4}}
assert(Counterflow(state,1,1,1,2),'live attack move')
local function stale(change,undo,reason)
    change(u) assert(not Counterflow(state,1,1,1,2),reason) undo(u)
end
stale(function(v)v.Dead=true end,function(v)v.Dead=nil end,'dead registration')
stale(function(v)v.Attached=true end,function(v)v.Attached=nil end,'transported')
stale(function(v)v.idle=true end,function(v)v.idle=nil end,'idle registration')
stale(function(v)v.M28EngAssignedAction=61 end,function(v)v.M28EngAssignedAction=78 end,'different job')
stale(function(v)v.M28OrdersLastOrders={{7}} end,function(v)v.M28OrdersLastOrders={{4}} end,'different order')
stale(function(v)v.M28LandPlatAndLZToMoveTo={1,3} end,function(v)v.M28LandPlatAndLZToMoveTo={1,1} end,'different destination')
stale(function(v)v.M28UnitPlateauAndZone={[1]={2,2}} end,function(v)v.M28UnitPlateauAndZone={[1]={1,2}} end,'different plateau')
stale(function(v)v.M28UnitPlateauAndZone={} end,function(v)v.M28UnitPlateauAndZone={[1]={1,2}} end,'missing origin')
stale(function(v)v.M28OrdersLastOrders=nil end,function(v)v.M28OrdersLastOrders={{4}} end,'missing order')
assert(not Counterflow(state,2,1,1,2),'other team')
state.EUnitsTrav=nil assert(not Counterflow(state,1,1,1,2),'missing roster')
local dest={BPByTechW={[1]=0,[2]=0,[3]=90}}
M28Map.tAllPlateaus={{M28PlateauLandZones={{Subteam={state}},{Subteam={dest},Midpoint={10,0,0}},{Subteam={dest},Midpoint={50,0,0}}}}}
local function request(action,tech,target,pool,assigned)
    transfer(action,tech,100,target,true,true,9,{},state,1,1,1,pool,assigned,false,nil,false,false)
end
local a,b,c=unit('a'),unit('b'),unit('c')
a.NemesisTrip={plateau=1,from=2,expires=190}
b.NemesisTrip={plateau=1,from=2,expires=190}
local pool,assigned={{a,b},{c},{}},{}
request(57,1,2,pool,assigned)
assert(assigned[1]==c and not assigned[2],'eligible higher tier still transfers')
assert(pool[1][1]==a and pool[1][2]==b and not pool[2][1],'held workers returned in tier order')
assert(c.NemesisTrip.from==1 and c.NemesisTrip.plateau==1 and c.NemesisTrip.expires==190,'accepted trip records origin and expiry')
-- Transfer cooldown must not reserve a worker against a local construction job.
assign(1,1,5,nil,true,false,1,{},state,1,1,1,pool,assigned,false)
assert(assigned[2]==b and b.M28EngAssignedAction==1,'local jobs retain held workers')
local low,high=unit('low'),unit('high')
low.NemesisTrip={plateau=1,from=2,expires=190}
high.NemesisTrip={plateau=1,from=2,expires=190}
pool,assigned={{low},{},{high}},{}
local before=calls
request(78,3,2,pool,assigned)
assert(calls==before and pool[1][1]==low and pool[3][1]==high and not assigned[1],'minimum tier and all-held pool')
now=190
request(78,3,2,pool,assigned)
assert(assigned[1]==high and pool[1][1]==low,'expiry releases exact minimum tier')
assert(high.NemesisTrip.expires==280,'attack move records next cooldown')
local other=unit('other') other.NemesisTrip={plateau=2,from=2,expires=999}
pool,assigned={{other},{},{}},{}
request(57,1,2,pool,assigned) assert(assigned[1]==other,'another plateau is not reversal')
local fresh=unit('fresh') pool,assigned={{fresh},{},{}},{}
refused=true request(57,1,2,pool,assigned) refused=false
assert(not fresh.NemesisTrip and pool[1][1]==fresh and not assigned[1],'rejected request never records trip')
local existing=unit('existing') existing.NemesisTrip={plateau=9,from=8,expires=700}
pool,assigned={{unit('new')},{},{}},{existing}
request(57,1,3,pool,assigned)
assert(existing.NemesisTrip.plateau==9 and existing.NemesisTrip.from==8,'previous assigned jobs retain trip history')
pool,assigned={{unit('T1')},{},{unit('T3')}},{}
route(57,1,500,2,true,true,9,{},state,1,1,1,pool,assigned,false,nil,false,false)
assert(last.tech==3 and last.bp==90 and assigned[1].name=='T3' and pool[1][1].name=='T1','zero lower-tier demand buckets do not attract T1')
pool,assigned={{unit('self')},{},{}},{}
before=calls
route(57,1,5,1,true,true,9,{},state,1,1,1,pool,assigned,false,nil,false,false)
assert(calls==before and pool[1][1].name=='self' and not assigned[1],'self transfer rejected')
local function send()
    pool,assigned={{unit('T1')},{},{unit('T3')}},{}
    route(57,1,40,2,true,true,9,{},state,1,1,1,pool,assigned,false,nil,false,false)
    return assigned[1]
end
state.EUnitsTrav={incoming()}
assert(send().name=='T3','incoming T1 cannot block specialist request')
dest.BPByTechW={30,0,0}
assert(not send(),'counterflow prevents duplicate unskilled transfers')
dest.BPByAct={10}
assert(send(),'specific extractor demand stays eligible')
dest.BPByAct=nil dest.ZCore=true
assert(send(),'core request stays eligible')
dest.ZCore=nil state.HasDangEnemy=true
assert(send(),'source evacuation stays eligible')
state.HasDangEnemy=nil owner=false
assert(send(),'non-Nemesis delegation unchanged')
owner=true state.EUnitsTrav=nil dest.HasDangEnemy=true
assert(not send(),'avoid unsafe minor targets')
dest.HasDangEnemy=nil
local x,y=unit('x'),unit('y')
x.NemesisTrip={plateau=1,from=2,expires=300}
y.NemesisTrip={plateau=1,from=2,expires=300}
local function crowded()
    pool,assigned={{x,unit('available'),y,unit('another'),unit('last')},{},{}},{}
    route(57,1,40,2,true,true,9,{},state,1,1,1,pool,assigned,false,nil,false,false)
    assert(table.getn(assigned)+table.getn(pool[1])==5 and assigned[1].name=='last')
end
crowded()
assert(table.getn(assigned)==2 and assigned[1].NemesisTrip.from==1 and assigned[2].NemesisTrip.from==1,'both workers record the trip')
assert(last.bp==10 and pool[1][1]==x and pool[1][3]==y,'pace routine transfers and restore unassigned workers')
dest.BPByAct={10}
crowded()
assert(last.bp==30 and table.getn(assigned)==5,'no remote cap when building extractors')
dest.BPByAct=nil
pool,assigned={{unit('first'),unit('second')},{},{}},{}
route(57,1,40,2,true,true,9,{},state,1,1,1,pool,assigned,false,nil,false,false)
assert(last.bp==30,'small teams unrestricted')
print('PASS live counterflow, stale registrations, transfer tiers, worker return, local jobs and cooldown')
"""

for layout in (mod/'hook/mods/m28-variant/lua/AI', mod/'lua/AI'):
    source = (layout/'M28Engineer.lua').read_text()
    start = source.index('    local function Counterflow(')
    end = source.index('    local online = ', start)
    gate_start = source.index("        if not water and skipDemand and type(extra) == 'number'")
    gate_end = source.index('    local reclaimers = ', gate_start)
    signature = '''local function route(action,tech,bp,extra,skipDemand,additive,priority,
        data,state,team,plateau,zone,available,assigned,water,faction,noAssist,spare)
'''
    program = setup + source[start:end] + signature + source[gate_start:gate_end] + cases
    subprocess.run([os.environ['VM'], '/dev/stdin'], input=program, text=True, check=True, timeout=20)
