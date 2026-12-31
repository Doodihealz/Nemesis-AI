-- Reuse the two existing order slots in mixed games. Both layouts install
-- Nemesis handlers here, with no script bit or second callback on click.
do
local standalone = true
for _, mod in (__active_mods or {}) do
    if mod.uid == '0d29f3a8-74a8-4458-ad1e-a1609bca6973' then standalone = false break end
end

local function toggleUnit(control, modifiers, subState)
    local state = subState
    if state == nil then state = control:IsChecked() end
    if control._mixedIcon then
        control._mixedIcon:Destroy()
        control._mixedIcon = nil
    end
    if subState == nil then Checkbox.OnClick(control) end
    SimCallback({Func = 'NemesisControl', Args = {Enable = not state}}, true)
end

local function selectionState(control, units, stat)
    if control._mixedIcon then
        control._mixedIcon:Destroy()
        control._mixedIcon = nil
    end
    local enabled, disabled = false, false
    for _, unit in units do
        if unit:GetStat(stat, 0).Value == 1 then enabled = true
        else disabled = true end
    end
    if enabled and disabled then
        control._mixedIcon = Bitmap(control, UIUtil.UIFile('/game/orders-panel/question-mark_bmp.dds'))
        LayoutHelpers.AtRightTopIn(control._mixedIcon, control, -2, 2)
        control._mixedIcon:DisableHitTest()
    end
    return enabled, disabled
end

local function initUnit(control, units)
    local enabled = selectionState(control, units, 'NemesisActive')
    control:SetCheck(enabled)
end

defaultOrdersTable['M28Toggle'] = {
    helpText = 'M28Toggle', preferredSlot = 10,
    behavior = toggleUnit, initialStateFunc = initUnit,
}

local function SetAutoCombatCheck(control, enabled)
    control:SetCheck(enabled)
    control.autoBadge:SetSolidColor(enabled and 'ff00664c' or 'ff26323a')
    control.autoLabel:SetColor(enabled and 'ff95ffce' or 'ffdde6ec')
end

local function InitAutoCombat(control)
    local badge = Bitmap(control)
    LayoutHelpers.SetDimensions(badge, 34, 13)
    LayoutHelpers.AtHorizontalCenterIn(badge, control)
    LayoutHelpers.AtBottomIn(badge, control, 2)
    badge:DisableHitTest()
    control.autoBadge = badge
    control.autoLabel = UIUtil.CreateText(badge, 'AUTO', 10, UIUtil.bodyFont, true)
    LayoutHelpers.AtCenterIn(control.autoLabel, badge)
    control.autoLabel:DisableHitTest()

    local enabled, disabled = selectionState(control, control._unit, 'NemesisAutoCombat')
    SetAutoCombatCheck(control, enabled and not disabled)
end

-- Campaign menu actions do not rebuild the order grid. Read the synced
-- stats again so the next click takes back a newly delegated selection.
local listening = false
local function watchCampaign()
    if listening or SessionIsReplay() then return end
    listening = true
    AddOnSyncHashedCallback(function(status)
        if not orderCheckboxMap or status.Army ~= GetFocusArmy() then return end
        local selection = GetSelectedUnits()
        if not selection or not selection[1] then return end
        local button = orderCheckboxMap.M28Toggle
        if button then initUnit(button, selection) end
        local auto = orderCheckboxMap.M28AutoCombat
        if auto then
            local enabled, disabled = selectionState(auto, auto._unit, 'NemesisAutoCombat')
            SetAutoCombatCheck(auto, enabled and not disabled)
        end
    end, 'RemasterCampaignControl', 'NemesisPlayerOrders')
end

local function ToggleAutoCombat(control)
    local enabled = not control:IsChecked()
    if control._mixedIcon then
        control._mixedIcon:Destroy()
        control._mixedIcon = nil
    end
    SetAutoCombatCheck(control, enabled)
    SimCallback({Func = 'NemesisAutoCombat', Args = {Enable = enabled}}, true)
end

defaultOrdersTable['M28AutoCombat'] = {
    helpText = 'M28AutoCombat', preferredSlot = 11,
    behavior = ToggleAutoCombat, initialStateFunc = InitAutoCombat,
}

local function allowed()
    local scenario = SessionGetScenarioInfo()
    return not SessionIsReplay() and scenario and scenario.Options and tonumber(scenario.Options.M28CombinedArmy) == 1
end

for _, order in {defaultOrdersTable.M28Toggle, defaultOrdersTable.M28AutoCombat} do
    local init = order.initialStateFunc
    order.initialStateFunc = function(control, selection)
        init(control, selection)
        if allowed() then watchCampaign() else control:Disable() end
    end
end

if standalone then
function CreateAltOrders(availableOrders, availableToggles, units)
    --Following is a copy of the FAF CreateAltOrders as at 2024-08-23 (with modification to add in a button for M28AI), refer to FAF for the copyright relating to this
    --the orders.lua file specifically has the copyright notice:
    -----------------------------------------------------------------
    -- File: lua/modules/ui/game/orders.lua
    -- Author: Chris Blackwell
    -- Summary: Unit orders UI
    -- Copyright © 2005 Gas Powered Games, Inc.  All rights reserved.
    -----------------------------------------------------------------

    -- TODO? it would indeed be easier if the alt orders slot was in the blueprint, but for now try
    -- to determine where they go by using preferred slots
    --ADDED FOR LOUD
    --LOG('About to define M28AddAbilityButtons')
    if categories.xnl0001 then
        --NOMADS is present which overwrites the below function
    else
        M28AddAbilityButtons = function(standardOrdersTable, availableOrders, units)
            -- Look for units in the selection that have special ability buttons
            -- If any are found, add the ability information to the standard order table
            if units and categories.ABILITYBUTTON and EntityCategoryFilterDown(categories.ABILITYBUTTON, units) then
                for index, unit in units do
                    local tempBP = UnitData[unit:GetEntityId()]
                    if tempBP.Abilities then
                        for abilityIndex, ability in tempBP.Abilities do
                            if ability.Active ~= false then
                                table.insert(availableOrders, abilityIndex)
                                standardOrdersTable[abilityIndex] = table.merged(ability, import("/lua/abilitydefinition.lua").abilities[abilityIndex])
                                standardOrdersTable[abilityIndex].behavior = AbilityButtonBehavior
                            end
                        end
                    end
                end
            end
        end
        --LOG('Finished defining M28AddAbilityButtons')

        M28AddAbilityButtons(standardOrdersTable, availableOrders, units)
    end

    local assistingUnitList = {}

    --- Pods
    local podUnits = {}
    local podStagingPlatforms = EntityCategoryFilterDown(categories.PODSTAGINGPLATFORM, units)
    local pods = EntityCategoryFilterDown(categories.POD, units)
    if not table.empty(units) and (not table.empty(podStagingPlatforms) or not table.empty(pods)) then
        local PodStagingPlatforms = EntityCategoryFilterDown(categories.PODSTAGINGPLATFORM, units)
        local Pods = EntityCategoryFilterDown(categories.POD, units)
        local assistingUnits = {}

        local file_exists = function(name)
            local file = DiskGetFileInfo(name)
            if file == false or file == nil then
                return false
            else
                return true
            end
        end
        local bFAFActive = false        --Initially did with LOUD as the check, but steam doesnt work using FAF approach (and does using LOUD), so its FAF that has done something different
        if file_exists('/lua/sim/navutils.lua') then
            bFAFActive = true
        else
            --LOUD or steam
        end

        if not table.empty(pods) then
            for _, pod in pods do
                table.insert(assistingUnits, pod:GetCreator())
            end
            podUnits['DroneL'] = pods
        elseif not table.empty(podStagingPlatforms) then
            assistingUnits = GetAssistingUnitsList(podStagingPlatforms)
            podUnits['DroneL'] = assistingUnits
        end

        if bFAFActive then
            if not table.empty(assistingUnits) then
                if table.getn(podStagingPlatforms) == 1 and table.empty(pods) then
                    table.insert(availableOrders, 'DroneL')
                    assistingUnitList['DroneL'] = {assistingUnits[1]}
                    if table.getn(assistingUnits) > 1 then
                        table.insert(availableOrders, 'DroneR')
                        assistingUnitList['DroneR'] = {assistingUnits[2]}
                        podUnits['DroneL'] = {assistingUnits[1]}
                        podUnits['DroneR'] = {assistingUnits[2]}
                    end
                else
                    table.insert(availableOrders, 'DroneL')
                    assistingUnitList['DroneL'] = assistingUnits
                end
            end
        else
            --Steam code (copy from steam orders.lua) - also the same as LOUD code
            if table.getn(PodStagingPlatforms) == 0 and table.getn(Pods) == 1 then
                assistingUnits[1] = Pods[1]:GetCreator()
                podUnits['DroneL'] = Pods[1]
                podUnits['DroneR'] = Pods[2]
            elseif table.getn(PodStagingPlatforms) == 1 then
                assistingUnits = GetAssistingUnitsList(PodStagingPlatforms)
                podUnits['DroneL'] = assistingUnits[1]
                podUnits['DroneR'] = assistingUnits[2]
            end
            if assistingUnits[1] then
                table.insert(availableOrders, 'DroneL')
                assistingUnitList['DroneL'] = assistingUnits[1]
            end
            if assistingUnits[2] then
                table.insert(availableOrders, 'DroneR')
                assistingUnitList['DroneR'] = assistingUnits[2]
            end
        end
    end

    --- External factories
    local exFacs = EntityCategoryFilterDown(categories.EXTERNALFACTORY + categories.EXTERNALFACTORYUNIT, units)
    if not table.empty(exFacs) and table.getn(exFacs) == table.getn(units) then
        -- make sure we've selected all external factories, or all external factory units
        if table.getn(EntityCategoryFilterDown(categories.EXTERNALFACTORY, exFacs)) == table.getn(units) or
                table.getn(EntityCategoryFilterDown(categories.EXTERNALFACTORYUNIT, exFacs)) == table.getn(units) then
            assistingUnitList['ExFac'] = {}
            -- finally, make sure our units are all of the same type
            local bp = exFacs[1]:GetUnitId()
            if table.getn(EntityCategoryFilterDown(categories[bp], exFacs)) == table.getn(exFacs) then
                for _, exFac in exFacs do
                    table.insert(assistingUnitList['ExFac'], exFac:GetCreator())
                end
                table.insert(availableOrders, 'ExFac')
            end
        end
    end

    ----------------------------------START OF ADDED CODE------------------------
    --M28AI toggle
    local iCategoriesToSearch = categories.ALLUNITS - categories.UNSELECTABLE
    if categories.ope6006 then iCategoriesToSearch = iCategoriesToSearch - categories.ope6006 end --excludes black sun as it uses the special rule (that we use for toggling M28AI), in case there might be compatibility issues
    if categories.uec1901 then iCategoriesToSearch = iCategoriesToSearch - categories.uec1901 end --(second black sun unit that uses rule 7)
    --[[if categories.xnl0001 then
        iCategoriesToSearch = iCategoriesToSearch - categories.xnl0001
    end --nomads ACU--]]
    local M28Units = EntityCategoryFilterDown(iCategoriesToSearch, units)
    if not table.empty(M28Units) then
        --LOG('TEMPCODE First unit M28Toggle value='..(M28Units[1]:GetStat('M28Toggle', 0).Value or 'nil')..'; First unit M28CombinedArmiesShowUI value='..(M28Units[1]:GetStat('M28CombinedArmiesShowUI', 0).Value or 'nil'))
        if (M28Units[1]:GetStat('M28CombinedArmiesShowUI', 0).Value or 0) == 1 then --looks like by default values will be 0; will set this to 1 via oncreate if combinedarmies is active
            assistingUnitList['M28Toggle'] = {}
            for _, Unit in M28Units do

                --LOUD tempest has a drone button that conflicts with M28's button, so dont try and add in such a case
                --if Unit:GetBlueprint().General.OrderOverrides.RULEUTC_SpecialToggle then
                --Dont add to avoid a conflict
                --else

                table.insert(assistingUnitList['M28Toggle'], Unit:GetCreator())
                --end
            end
            table.insert(availableOrders, 'M28Toggle')
        end
    end
    -- Only completed, eligible human factories expose this stat. Zero means off.
    if not SessionIsReplay() then
        local factories = {}
        local army = GetFocusArmy()
        for _, factory in EntityCategoryFilterDown(categories.STRUCTURE * categories.FACTORY, units) do
            if factory:GetArmy() == army and factory:GetStat('M28AutoCombat', -1).Value >= 0 then
                table.insert(factories, factory)
            end
        end
        if not table.empty(factories) then
            assistingUnitList['M28AutoCombat'] = factories
            table.insert(availableOrders, 'M28AutoCombat')
        end
    end
    ----------------------------------END OF ADDED CODE------------------------

    -- Determine what slots to put alt orders
    -- We first want a table of slots we want to fill, and what orders want to fill them
    local desiredSlot = {}
    local usedSpecials = {}
    for index, availOrder in availableOrders do
        if standardOrdersTable[availOrder] then
            local preferredSlot = standardOrdersTable[availOrder].preferredSlot
            if not desiredSlot[preferredSlot] then
                desiredSlot[preferredSlot] = {}
            end
            table.insert(desiredSlot[preferredSlot], availOrder)
        else
            if specialOrdersTable[availOrder] ~= nil then
                specialOrdersTable[availOrder].behavior()
                usedSpecials[availOrder] = true
            end
        end
    end

    for index, availToggle in availableToggles do
        if standardOrdersTable[availToggle] then
            local preferredSlot = standardOrdersTable[availToggle].preferredSlot
            if not desiredSlot[preferredSlot] then
                desiredSlot[preferredSlot] = {}
            end
            table.insert(desiredSlot[preferredSlot], availToggle)
        else
            if specialOrdersTable[availToggle] ~= nil then
                specialOrdersTable[availToggle].behavior()
                usedSpecials[availToggle] = true
            end
        end
    end

    for i, specialOrder in specialOrdersTable do
        if not usedSpecials[i] and specialOrder.notAvailableBehavior then
            specialOrder.notAvailableBehavior()
        end
    end

    -- Now go through that table and determine what doesn't fit and look for slots that are empty
    -- Since this is only alt orders, just deal with slots 7-12
    local orderInSlot = {}

    -- Go through first time and add all the first entries to their preferred slot
    for slot = firstAltSlot, numSlots do
        if desiredSlot[slot] then
            orderInSlot[slot] = desiredSlot[slot][1]
        end
    end

    -- Now put any additional entries wherever they will fit
    for slot = firstAltSlot, numSlots do
        if desiredSlot[slot] and table.getn(desiredSlot[slot]) > 1 then
            for index, item in desiredSlot[slot] do
                if index > 1 then
                    local foundFreeSlot = false
                    for newSlot = firstAltSlot, numSlots do
                        if not orderInSlot[newSlot] then
                            orderInSlot[newSlot] = item
                            foundFreeSlot = true
                            break
                        end
                    end
                    if not foundFreeSlot then
                        SPEW("No free slot for order: " .. item)
                        -- Could break here, but don't, then you'll know how many extra orders you have
                    end
                end
            end
        end
    end

    -- Now map it the other direction so it's order to slot
    local slotForOrder = {}
    for slot, order in orderInSlot do
        slotForOrder[order] = slot
    end

    -- Create the alt order buttons
    for index, availOrder in availableOrders do
        if not standardOrdersTable[availOrder] then continue end -- Skip any orders we don't have in our table
        if not commonOrders[availOrder] and slotForOrder[availOrder] ~= nil then
            local orderInfo = standardOrdersTable[availOrder] or AbilityInformation[availOrder]
            local orderCheckbox = AddOrder(orderInfo, slotForOrder[availOrder], true)

            orderCheckbox._order = availOrder

            if standardOrdersTable[availOrder].script then
                orderCheckbox._script = standardOrdersTable[availOrder].script
            end

            if standardOrdersTable[availOrder].cursor then
                orderCheckbox._cursor = standardOrdersTable[availOrder].cursor
            end

            if assistingUnitList[availOrder] then
                orderCheckbox._unit = assistingUnitList[availOrder]
            end

            if podUnits[availOrder] then
                orderCheckbox._pod = podUnits[availOrder]
            end

            if orderInfo.initialStateFunc then
                orderInfo.initialStateFunc(orderCheckbox, currentSelection)
            end

            orderCheckboxMap[availOrder] = orderCheckbox
        end
    end

    for index, availToggle in availableToggles do
        if not standardOrdersTable[availToggle] then continue end -- Skip any orders we don't have in our table
        if not commonOrders[availToggle] and slotForOrder[availToggle] ~= nil then
            local orderInfo = standardOrdersTable[availToggle] or AbilityInformation[availToggle]
            local orderCheckbox = AddOrder(orderInfo, slotForOrder[availToggle], true)

            orderCheckbox._order = availToggle

            if standardOrdersTable[availToggle].script then
                orderCheckbox._script = standardOrdersTable[availToggle].script
            end

            if assistingUnitList[availToggle] then
                orderCheckbox._unit = assistingUnitList[availToggle]
            end

            if orderInfo.initialStateFunc then
                orderInfo.initialStateFunc(orderCheckbox, currentSelection)
            end

            orderCheckboxMap[availToggle] = orderCheckbox
        end
    end
end
end
end

-- Both layouts use the same Nemesis badge and selection state.
do
    local badge = import('/mods/nemesis-ai/lua/ui/NemesisBadge.lua')
    local frame = UIUtil.SkinnableFile('/game/orders/basic-empty_bmp.dds', true)
    local originalBitmaps = GetOrderBitmapNames
    GetOrderBitmapNames = function(bitmapId)
        if bitmapId ~= 'NemesisControl' then
            return originalBitmaps(bitmapId)
        end
        -- Use the skin's empty order frame. The order grid supplies hover glow.
        return frame, frame, frame, frame, frame, frame, 'UI_Action_MouseDown', 'UI_Action_Rollover'
    end

    local function inset(control, size)
        local panel = Bitmap(control)
        LayoutHelpers.SetDimensions(panel, size, size)
        LayoutHelpers.AtCenterIn(panel, control)
        panel:DisableHitTest()
        return panel
    end

    local function addCrest(control, auto)
        local rim = inset(control, 38)
        local plate = inset(control, 34)
        local crest = Bitmap(control)
        badge.Apply(crest)
        local size = auto and 22 or 32
        LayoutHelpers.SetDimensions(crest, size, size)
        LayoutHelpers.AtCenterIn(crest, control, auto and -6 or 0)

        local onCheck = control.OnCheck
        control.OnCheck = function(self, checked)
            rim:SetSolidColor(checked and 'ff41efc4' or 'ff233d51')
            plate:SetSolidColor(checked and 'ff04453f' or 'ff0b1722')
            onCheck(self, checked)
        end
        local disable, enable = control.OnDisable, control.OnEnable
        control.OnDisable = function(self)
            disable(self)
            self:SetAlpha(0.45, true)
        end
        control.OnEnable = function(self)
            enable(self)
            self:SetAlpha(1, true)
        end

    end

    local function brandOrder(order, auto)
        if not order then return end
        order.bitmapId = 'NemesisControl'
        local initialize = order.initialStateFunc
        order.initialStateFunc = function(control, selection, subCheck)
            -- Draw below the AUTO ribbon and the mixed-selection question mark.
            addCrest(control, auto)
            initialize(control, selection, subCheck)
            if control.autoBadge then
                LayoutHelpers.SetDimensions(control.autoBadge, 34, 12)
                LayoutHelpers.AtBottomIn(control.autoBadge, control, 6)
            end
            if control._mixedIcon then control._mixedIcon:DisableHitTest() end
        end
    end

    brandOrder(defaultOrdersTable.M28Toggle, false)
    brandOrder(defaultOrdersTable.M28AutoCombat, true)
end
