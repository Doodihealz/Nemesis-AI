-- Real selection, order-grid hit test and real simulation callback; no mocked UI or sim APIs.
ForkThread(function()
    WaitSeconds(8)
    local units = GetArmyAvatars()
    assert(units and units[1], 'no human commander')
    local unit = units[1]
    SelectUnits({unit})
    for i = 1, 40 do
        if table.getn(GetSelectedUnits() or {}) == 1 then break end
        WaitSeconds(0.25)
        SelectUnits({unit})
    end
    assert(table.getn(GetSelectedUnits() or {}) == 1, 'selection failed')
    WaitSeconds(2)
    local grid = import('/lua/ui/game/orders.lua').controls.orderButtonGrid
    local function button(key)
        local cols, rows = grid:GetDimensions()
        for row = 1, rows do
            for col = 1, cols do
                local c = grid:GetItem(col, row)
                if c and c._order == key then return c end
            end
        end
    end
    local function click(key)
        local c = assert(button(key), 'missing order ' .. key)
        local x, y = (c.Left() + c.Right()) / 2, (c.Top() + c.Bottom()) / 2
        moho64ui_MouseMove(x, y)
        WaitSeconds(0.2)
        moho64ui_MouseButton('Left', true, x, y)
        moho64ui_MouseButton('Left', false, x, y)
        WaitSeconds(2)
    end
    local function stat(k) return unit:GetStat(k, 0).Value end
    local function expect(k, v)
        local actual = stat(k)
        assert(actual == v, k .. ' expected ' .. v .. ' got ' .. tostring(actual))
    end
    expect('NemesisActive', 0)
    click('M28Toggle')
    expect('NemesisActive', 1)
    expect('M28Active', 0)
    click('M28Toggle')
    expect('NemesisActive', 0)
    expect('M28Active', 0)
    LOG('CLICK_TEST_PASS')
end)
