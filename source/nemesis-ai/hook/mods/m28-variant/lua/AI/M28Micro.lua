-- Same dodge routine as standalone Nemesis, with a per-bomb shield cache.
-- @NEMESIS PART DodgeBomb

local inheritedShot = ConsiderDodgingShot
-- @NEMESIS PART DodgeShot

-- The module is shared in mixed games. Keep other defenders and
-- unaimed ground fire on the parent's handler.
local nemesisShot = ConsiderDodgingShot
ConsiderDodgingShot = function(unit, weapon)
    local target = weapon.GetCurrentTarget and not weapon:BeenDestroyed() and weapon:GetCurrentTarget()
    if M28UnitInfo.IsUnitValid(target) and target.GetAIBrain and target:GetAIBrain().NemesisAI then
        return nemesisShot(unit, weapon)
    end
    return inheritedShot(unit, weapon)
end

-- Match the adjacent zone's zero reach for units without direct fire.
-- Keep the same threat test for every army sharing this module.
-- @NEMESIS PART AllIn

-- @NEMESIS PART Tactics
