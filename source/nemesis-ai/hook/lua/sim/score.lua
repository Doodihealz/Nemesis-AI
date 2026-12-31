-- The UI's scenario table lacks ArmySetup. Send just the public slot identities
-- in the initial sync, even when scores are hidden or AI names are customized.
do
    local start = init
    function init()
        start()
        local slots = {}
        for index, brain in ArmyBrains do
            if brain.NemesisAI then slots[index] = true end
        end
        if next(slots) then Sync.NemesisSlots = slots end
    end
end
