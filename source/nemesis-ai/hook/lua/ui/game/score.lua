do
    local badge = import('/mods/nemesis-ai/lua/ui/NemesisBadge.lua')
    local setup = SetupPlayerLines

    -- Attach to the army row so sorting, focus changes and defeat skulls
    -- continue to work. Keep the score and resource columns anchored.
    function badge.refresh()
        if not controls.armyLines then return end
        local armies = GetArmiesTable().armiesTable
        for _, row in controls.armyLines do
            if row.faction and row.name and not row.nemesisBadge and badge.Matches(row.armyID, armies[row.armyID]) then
                local icon = Bitmap(row)
                badge.Apply(icon)
                LayoutHelpers.SetDimensions(icon, 14, 14)
                LayoutHelpers.CenteredRightOf(icon, row.faction, 1)
                LayoutHelpers.AnchorToRight(row.name, icon, 2)
                row.nemesisBadge = icon
            end
        end
    end

    function SetupPlayerLines()
        setup()
        badge.refresh()
    end
end
