
-- Nemesis strategy, shared by standalone and mixed skirmishes.
do
    local LandOwner = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandOwner
    local attack = HaveEnoughThreatToAttack
    HaveEnoughThreatToAttack = function(plateau, zone, data, state, ours, theirs, firebase, close, team, override, openFight)
        -- The caller rules out enemy commanders. Check the numeric PD threat here.
        -- Count the troops already present before committing to a contested deposit.
        if openFight and not override and firebase == 0 and theirs > 0 and ours > theirs * 1.10
            and (state[M28Map.subrefThreatEnemyDFStructures] or 0) == 0
            and ours <= theirs * 1.25 and (data[M28Map.subrefLZOrWZMexCount] or 0) > 0
            and (state[M28Map.subrefLZThreatAllyMobileDFTotal] or 0) > theirs * 1.10
            and state[M28Map.refiEnemyAirToGroundThreat] == 0
            and LandOwner(team, M28Team, M28Map, M28Overseer) then
            override = 1.10
        end
        return attack(plateau, zone, data, state, ours, theirs, firebase, close, team, override, openFight)
    end
end

do
    -- Leave delayed extractor decisions on their normal retry schedule.
    local allowed=SafeToUpgradeUnit
    SafeToUpgradeUnit=function(unit)
        if M28Orders.NemesisHoldTech3(unit) then return false end
        return allowed(unit)
    end
end
