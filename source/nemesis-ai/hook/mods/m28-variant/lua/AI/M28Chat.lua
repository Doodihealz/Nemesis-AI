
do
    local send = SendMessage
    SendMessage = function(brain, kind, text, delay, interval, allies, wait, cue, bank, recipient)
        -- Capacity management still runs. Its random complaint gives
        -- players no actionable information.
        if kind == 'UnitCap' and brain and brain.NemesisAI then return end
        if kind == 'LoadingMap' and brain and brain.NemesisAI then text = 'Nemesis AI is analysing the map.' end
        return send(brain, kind, text, delay, interval, allies, wait, cue, bank, recipient)
    end
end
