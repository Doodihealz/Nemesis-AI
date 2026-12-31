if CreateDiplomacyEntry then
    local badge = import('/mods/nemesis-ai/lua/ui/NemesisBadge.lua')
    local createEntry = CreateDiplomacyEntry
    CreateDiplomacyEntry = function(parent, data, isAlly)
        local entry = createEntry(parent, data, isAlly)
        if entry and entry.typeIcon and badge.Matches(data.armyIndex, data) then
            -- Preserve the original AI icon's scaled bounds and faction alignment.
            local icon = entry.typeIcon
            local w, h = icon.Width(), icon.Height()
            badge.Apply(icon)
            icon.Width:Set(w)
            icon.Height:Set(h)
        end
        return entry
    end
end
