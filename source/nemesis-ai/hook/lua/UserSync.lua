if AddOnSyncHashedCallback then
    AddOnSyncHashedCallback(function(slots)
        local badge = import('/mods/nemesis-ai/lua/ui/NemesisBadge.lua')
        badge.slots = slots
        if badge.refresh then badge.refresh() end
    end, 'NemesisSlots', 'NemesisBadge')
end
