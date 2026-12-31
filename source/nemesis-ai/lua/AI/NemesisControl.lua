-- Human delegation has its own orders. Never turn a player into a skirmish
-- brain or enable a second planner on the same unit.
local policy = import('/mods/nemesis-ai/lua/AI/NemesisPlayerOrders.lua')
local factories = categories.STRUCTURE * categories.FACTORY * (categories.LAND + categories.AIR + categories.NAVAL)
    - categories.ORBITALSYSTEM - categories.EXTERNALFACTORYUNIT
local transports = categories.AIR * (categories.TRANSPORTATION + categories.TRANSPORTFOCUS)
    - categories.GROUNDATTACK - categories.ANTINAVY
local combat = categories.MOBILE * (categories.LAND + categories.AIR + categories.NAVAL)
    * (categories.DIRECTFIRE + categories.INDIRECTFIRE + categories.ANTIAIR
        + categories.ANTINAVY + categories.BOMBER + categories.GROUNDATTACK)
    - categories.COMMAND - categories.SUBCOMMANDER - categories.ENGINEER - categories.FIELDENGINEER
    - categories.SCOUT - categories.POD - transports

function Campaign()
    return ScenarioInfo.type == 'campaign' and ScenarioInfo.Options.RemasterCampaignAssist
        and tonumber(ScenarioInfo.Options.M28CombinedArmy) == 1
end

local function player(brain)
    return brain and brain.BrainType == 'Human' and not brain:IsDefeated() and not ScenarioInfo.OpEnded
        and tonumber(ScenarioInfo.Options.M28CombinedArmy) == 1
end

local function owned(brain, unit)
    return unit and not IsDestroyed(unit) and not unit.Dead and unit:GetAIBrain() == brain
        and unit.Army == brain:GetArmyIndex()
end

local function available(unit)
    local c = unit:GetBlueprint().CategoriesHash
    return c.SELECTABLE and not c.INSIGNIFICANTUNIT and not c.UNSELECTABLE
        and not unit:IsUnitState('UnSelectable') and not unit:IsUnitState('BlockCommandQueue')
end

local function stateFor(brain)
    if not brain.NemesisDelegation then
        brain.NemesisDelegation = {units={}, cursor=1, epoch=0}
    end
    return brain.NemesisDelegation
end

local function enroll(state, unit)
    if unit.NemesisController ~= state then
        table.insert(state.units, unit)
    elseif unit.NemesisActive then return end
    unit.NemesisController = state
    unit.NemesisActive = true
    unit.M28Active = false
    unit:UpdateStat('M28Active', 0)
    unit:UpdateStat('NemesisActive', 1)
end

local function release(unit)
    if unit.NemesisActive then policy.Release(unit) end
    unit.NemesisActive = false
    unit:UpdateStat('NemesisActive', 0)
end

-- Revisit units that were incomplete, locked by a mission script or acquired
-- without a factory. Holds expire only on a new full-army handoff.
local function refresh(brain, state)
    for _, unit in brain:GetListOfUnits(categories.ALLUNITS, false, false) do
        if owned(brain, unit) and not (unit.NemesisController == state and unit.NemesisActive) and unit:GetFractionComplete() >= 1
            and unit.NemesisHold ~= state.epoch and available(unit) then
            enroll(state, unit)
        end
    end
    state.nextScan = GetGameTick() + 10
end

-- One rotating queue per player. A manual release invalidates the entry
-- immediately, including when it is waiting for its turn in a large army.
local function run(brain, state, generation)
    while brain.NemesisDelegation == state and state.worker == generation and player(brain) do
        if state.all and GetGameTick() >= state.nextScan then refresh(brain, state) end
        local n = table.getn(state.units)
        if n == 0 and not state.all then break end
        for i = 1, math.min(n, 16) do
            if state.cursor > n then state.cursor = 1 end
            local index = state.cursor
            local unit = state.units[index]
            if not owned(brain, unit) or unit.NemesisController ~= state or not unit.NemesisActive or unit.M28Active then
                if unit and not IsDestroyed(unit) and not unit.Dead and unit.NemesisController == state then
                    unit.NemesisController = nil
                    if unit.NemesisActive then unit.NemesisActive = nil end
                    unit:UpdateStat('NemesisActive', 0)
                end
                state.units[index] = state.units[n]
                state.units[n] = nil
                n = n - 1
                if n == 0 then break end
            else
                state.cursor = index + 1
                if unit:GetFractionComplete() >= 1 and available(unit) then
                    -- A modded unit with an invalid order must not stop the
                    -- roster scan or strand every subsequent reinforcement.
                    local ok, err = pcall(policy.Review, brain, unit, state)
                    if not ok then
                        unit.NemesisNextReview = GetGameTick() + 100
                        if not state.warned then
                            state.warned = true
                            WARN('Nemesis delegation failed for '..tostring(unit.UnitId)..' '..tostring(err))
                        end
                    end
                end
            end
        end
        WaitTicks(n > 16 and 1 or 5)
    end
    if state.worker == generation then state.running = false end
end

local function start(brain, state)
    if state.running then return end
    state.running = true
    state.worker = (state.worker or 0) + 1
    ForkThread(run, brain, state, state.worker)
end

function SetUnit(unit, enable)
    local brain = unit:GetAIBrain()
    if not player(brain) or not owned(brain, unit) or (enable and not available(unit)) then return false end
    local state = stateFor(brain)
    if enable then
        unit.NemesisHold = nil
        enroll(state, unit)
        start(brain, state)
    else
        unit.NemesisHold = state.all and state.epoch or nil
        release(unit)
    end
    return true
end

function SetAuto(factory, enable)
    local brain = factory:GetAIBrain()
    if not player(brain) or not owned(brain, factory) or factory:GetFractionComplete() < 1
        or (enable and not available(factory)) or not EntityCategoryContains(factories, factory) then return false end
    if factory.M28AutoCombat then factory:SetM28AutoCombat(false) end
    factory.NemesisAutoArmy = enable and factory.Army or nil
    factory:UpdateStat('NemesisAutoCombat', enable and 1 or 0)
    return true
end

function RolledOff(factory, unit)
    if not unit or IsDestroyed(unit) or unit.Dead or unit.Army ~= factory.Army
        or unit:GetFractionComplete() < 1 or unit.NemesisActive ~= nil then return end
    local brain = factory:GetAIBrain()
    local state = brain.NemesisDelegation
    if (state and state.all) or (factory.NemesisAutoArmy == factory.Army and EntityCategoryContains(combat, unit)) then
        SetUnit(unit, true)
    end
end

function FullArmy(brain, enable)
    if not Campaign() or not player(brain) then return end
    local state = stateFor(brain)
    state.all = enable
    if enable then
        state.epoch = state.epoch + 1
        refresh(brain, state)
        start(brain, state)
    else
        for _, unit in brain:GetListOfUnits(categories.ALLUNITS, false, false) do
            if owned(brain, unit) then
                if unit.NemesisAutoArmy then SetAuto(unit, false) end
                unit.NemesisHold = nil
                if unit.NemesisController == state then
                    release(unit)
                    unit.NemesisController = nil
                end
            end
        end
        brain.NemesisDelegation = nil
    end
end

function Report(brain, message, restore)
    if not Campaign() or not player(brain) then return end
    local state = brain.NemesisDelegation
    -- The menu requests status after loading a save. Replace a restored
    -- thread token even if the engine did not restore the actual worker.
    if restore and state and (state.all or state.units[1]) then
        state.running = false
        start(brain, state)
    end
    local mode = 'Manual'
    if state and state.all then
        mode = 'Full army'
        start(brain, state)
    else
        for _, unit in brain:GetListOfUnits(categories.ALLUNITS, false, false) do
            if owned(brain, unit) and (unit.NemesisActive or unit.NemesisAutoArmy == unit.Army) then
                mode = 'Helping'
                break
            end
        end
    end
    Sync.RemasterCampaignControl = {Army=brain:GetArmyIndex(), Mode=mode, Message=message}
end
