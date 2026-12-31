-- Offscreen UI regression. Synthetic selection stats, real game hook loading,
-- order grid, hit testing, textures and event handlers. Intercept sim requests.
ForkThread(function()
    WaitFrames(75)
    local orders = import('/lua/ui/game/orders.lua')
    local tips = import('/lua/ui/help/tooltips.lua').Tooltips
    local grid = orders.controls.orderButtonGrid
    local crests = {}
    if nemesis then
        local badge = import('/mods/nemesis-ai/lua/ui/NemesisBadge.lua')
        local apply = badge.Apply
        badge.Apply = function(icon)
            apply(icon)
            crests[icon:GetParent()] = icon
        end
        assert(tips.M28Toggle.title == 'Nemesis AI Control')
        assert(tips.M28AutoCombat.title == 'Nemesis Auto AI')
        for _, key in {'M28Toggle', 'M28AutoCombat'} do
            assert(not string.find(tips[key].description, 'M28'))
        end
    elseif m28 then
        assert(tips.M28Toggle.title == 'Toggle M28AI logic')
        assert(tips.M28AutoCombat.title == 'M28 Auto Combat')
    else
        assert(not tips.M28Toggle and not tips.M28AutoCombat)
    end

    local function factory(state)
        return {
            GetBlueprint = function() return __blueprints.urb0101 end,
            GetEntityId = function() return 1 end,
            GetCreator = function(self) return self end,
            GetArmy = function() return GetFocusArmy() end,
            GetStat = function(self, key)
                if key == 'M28CombinedArmiesShowUI' then return {Value=1} end
                if nemesis and (key == 'M28Active' or key == 'M28AutoCombat') then return {Value=0} end
                return {Value=state}
            end,
        }
    end
    local off, on = factory(0), factory(1)
    orders.UnitData = {[1]={}}
    orders.EntityCategoryFilterDown = function(category, selection)
        if EntityCategoryContains(category, 'urb0101') then return selection end
        return {}
    end
    orders.SessionIsReplay = function() return false end
    local calls, bits, last = 0, 0
    orders.ToggleScriptBit = function(units, bit, state)
        assert(bit == 7 and state == units[1].expected)
        bits = bits + 1
    end
    orders.SimCallback = function(data, useSelection)
        assert(useSelection)
        calls = calls + 1
        last = data
    end

    local function selectFactories(units)
        orders.SetAvailableOrders({}, {}, units)
        local cols, rows = grid:GetDimensions()
        local buttons = {}
        for row = 1, rows do
            for col = 1, cols do
                local c = grid:GetItem(col, row)
                if c and (c._order == 'M28Toggle' or c._order == 'M28AutoCombat') then
                    assert(not buttons[c._order])
                    buttons[c._order] = c
                elseif c then
                    assert(not crests[c] and c._data.bitmapId ~= 'NemesisControl')
                end
            end
        end
        return buttons.M28Toggle, buttons.M28AutoCombat
    end

    local function checkButton(c, auto, checked, mixed)
        local key = auto and 'M28AutoCombat' or 'M28Toggle'
        assert(c and c._curHelpText == key and c:IsChecked() == checked)
        assert((c._mixedIcon ~= nil) == mixed)
        if auto then assert(c.autoLabel:GetText() == 'AUTO') end
        if nemesis then
            local icon = crests[c]
            assert(c._data.bitmapId == 'NemesisControl' and icon and icon:IsHitTestDisabled())
            local png = icon._filename._texture()
            assert(png == '/mods/nemesis-ai/textures/ui/nemesis.png' and GetTextureDimensions(png) >= 126)
            if auto then assert(icon.Bottom() <= c.autoBadge.Top() + 1) end
            if mixed then assert(c._mixedIcon:IsHitTestDisabled()) end
        else
            assert(c._data.bitmapId == 'M28charge')
        end
        for _, state in c._states do
            for _, file in state do
                local path = file()
                assert(DiskGetFileInfo(path) and GetTextureDimensions(path) > 0, path)
                assert((string.find(path, 'M28charge', 1, true) == nil) == nemesis)
            end
        end
        c:Disable()
        assert(c:IsDisabled() and c._controlState == 'disabled')
        if nemesis then assert(c:GetAlpha() < 0.5) end
        c:Enable()
        assert(not c:IsDisabled() and c:GetAlpha() == 1)
        local before, beforeBits = calls, bits
        c:HandleEvent({Type='MouseEnter', Modifiers={}})
        assert(c._controlState == 'over')
        c:HandleEvent({Type='ButtonPress', Modifiers={}})
        c:HandleEvent({Type='MouseExit', Modifiers={}})
        assert(c._controlState == 'normal' and c:IsChecked() ~= checked and not c._mixedIcon)
        assert(calls == before + 1 and bits == beforeBits + ((auto or nemesis) and 0 or 1))
        if nemesis then
            assert(last.Func == (auto and 'NemesisAutoCombat' or 'NemesisControl'))
        else
            assert(last.Func == (auto and 'M28AutoCombat' or 'M28SharedArmiesCallback'))
        end
        assert(last.Args.Enable == not checked)
    end

    if nemesis or m28 then
        for _, pair in {{{off}, false, false}, {{on}, true, true}, {{off, on}, true, false}} do
            local units, controlState, autoState = unpack(pair)
            units[1].expected = controlState
            local toggle, auto = selectFactories(units)
            checkButton(toggle, false, controlState, units[2] ~= nil)
            checkButton(auto, true, autoState, units[2] ~= nil)
        end
        orders.SessionIsReplay = function() return true end
        local toggle, auto = selectFactories({off})
        assert(toggle and not auto)
    else
        local toggle, auto = selectFactories({off})
        assert(not toggle and not auto)
    end
    LOG('ORDER_TEST_PASS callbacks='..calls..' bits='..bits)
end)
