-- The Seraphim factory coroutine can resume from WaitFor(slider) after
-- cancellation destroyed the product. Finish only the effect in that case.
do
    local fraction = UnitGetFractionComplete
    if fraction then
        UnitGetFractionComplete = function(unit)
            if unit.Dead or unit:BeenDestroyed() then return 1 end
            return fraction(unit)
        end
    end
end
