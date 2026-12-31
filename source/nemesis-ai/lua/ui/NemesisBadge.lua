slots = false
refresh = false
-- Reuse the mod manager logo. Small icons show just its crest.
function Apply(icon)
    icon:SetTexture('/mods/nemesis-ai/textures/ui/nemesis.png')
    icon:SetUV(0.10, 0.01, 0.90, 0.807)
    icon:DisableHitTest()
end

function Matches(index, data)
    if not data or data.human or data.civilian then return false end
    if slots then return slots[index] end
    -- The scoreboard can be created before the first sync or after loading a save.
    local nickname = data.nickname or ''
    return string.find(nickname, 'AIX: Nemesis AI', 1, true) ~= nil
        or string.find(nickname, 'AI: Nemesis AI', 1, true) ~= nil
end
