-- The engine looks up this class by the distinct lobby key. M28 also reads
-- the army setup directly for doctrine, AIx and team discovery.
do
    local location = '/mods/nemesis-ai'
    for _, mod in __active_mods do
        if mod.uid == '0d29f3a8-74a8-4458-ad1e-a1609bca6973' then location = '/mods/m28-variant' end
    end
    local parent = import(location .. '/lua/AI/M28Brain.lua').NewAIBrain
    local brain = Class(parent) {
        OnCreateAI = function(self, planName)
            local setup = ScenarioInfo.ArmySetup[self.Name]
            self.NemesisAI = true
            self.NemesisPersonality = 'nemesisai'
            setup.AIPersonality = 'm28ai'
            parent.OnCreateAI(self, planName)
            import('/mods/nemesis-ai/lua/AI/NemesisBasilisk.lua').Start(self)
        end,
    }
    keyToBrain = keyToBrain or {}
    keyToBrain.nemesisai = brain
    -- Older setups can still request a retired key. All use the same adaptive brain.
    for _, suffix in {'e', 'air', 'land', 'rush', 'tech', 'turtle', 'navy', 'random'} do
        keyToBrain['nemesisai' .. suffix] = brain
    end
end
