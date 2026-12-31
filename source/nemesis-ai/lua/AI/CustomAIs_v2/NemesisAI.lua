AI = {
    Name = 'AI: Nemesis AI',
    Version = '1',
    AIList = {
        {
            key = 'nemesisai',
            name = 'AI: Nemesis AI',
            rating = 1100,
            ratingCheatMultiplier = 0.0,
            ratingBuildMultiplier = 0.0,
            ratingOmniBonus = 0,
            ratingMapMultiplier = {
                [256] = 0.7895,   -- 5x5 (was 0.778)
                [512] = 1,   -- 10x10
                [1024] = 1.05,  -- 20x20
                [2048] = 1, -- 40x40
                [4096] = 0.9,  -- 80x80
            }
        },
    },
    CheatAIList = {},
}
