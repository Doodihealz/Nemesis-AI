-- Only one runtime owns events, AUTO controls, navigation and team state.
do
local standalone = true
for _, mod in (__active_mods or {}) do
    if mod.uid == '0d29f3a8-74a8-4458-ad1e-a1609bca6973' then standalone = false break end
end
if standalone then
function ClassSimple(specs)
    return Class(specs)
end
end
end
