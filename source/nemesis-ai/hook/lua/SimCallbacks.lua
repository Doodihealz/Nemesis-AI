-- Both unit buttons and the campaign menu enter through these checked orders.
-- Never accept an army index or unit list from the callback payload.
local function delegate(action, units, campaign)
    if tonumber(ScenarioInfo.Options.M28CombinedArmy) ~= 1 or ScenarioInfo.OpEnded then return end
    local army = GetCurrentCommandSourceArmy()
    local brain = army and ArmyBrains[army]
    if not brain or brain.BrainType ~= 'Human' or brain:IsDefeated() or not OkayToMessWithArmy(army) then return end
    local control = import('/mods/nemesis-ai/lua/AI/NemesisControl.lua')
    if campaign and not control.Campaign() then return end
    local message
    if action == 'all' or action == 'manual' then
        control.FullArmy(brain, action == 'all')
    elseif action == 'help' or action == 'take' or action == 'auto' or action == 'noauto' then
        local set = (action == 'auto' or action == 'noauto') and control.SetAuto or control.SetUnit
        local enable = action == 'help' or action == 'auto'
        message = 'Select your available units first'
        for _, unit in SecureUnits(units) do
            if unit.Army == army and not unit.Dead and set(unit, enable) then message = nil end
        end
    elseif action ~= 'status' then return end
    control.Report(brain, message, action == 'status')
end

Callbacks.NemesisControl = function(data, units)
    if type(data) == 'table' and type(data.Enable) == 'boolean' then
        delegate(data.Enable and 'help' or 'take', units)
    end
end

Callbacks.NemesisAutoCombat = function(data, units)
    if type(data) == 'table' and type(data.Enable) == 'boolean' then
        delegate(data.Enable and 'auto' or 'noauto', units)
    end
end

Callbacks.NemesisCampaignControl = function(data, units)
    if type(data) == 'table' then delegate(data.Action, units, true) end
end

-- Campaign Assist loads after Nemesis and installs its own legacy handler.
-- Map just its menu request at dispatch, preserving the engine's dispatcher
-- and leaving the original mod and all unrelated callbacks untouched.
local dispatch = DoCallback
function DoCallback(name, data, units)
    if name == 'RemasterCampaignControl' and ScenarioInfo.type == 'campaign'
        and ScenarioInfo.Options.RemasterCampaignAssist then
        name = 'NemesisCampaignControl'
    end
    return dispatch(name, data, units)
end
