
do
    local send = SendMessage
    SendMessage = function(brain, kind, text, delay, interval, allies, wait, cue, bank, recipient)
        if kind == 'LoadingMap' and brain and brain.NemesisAI then text = 'Nemesis AI is analysing the map.' end
        return send(brain, kind, text, delay, interval, allies, wait, cue, bank, recipient)
    end
end
