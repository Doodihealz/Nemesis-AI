-- The factory queue and its combat output have independent owners. In
-- mixed games the parent exposes the existing AUTO slot. Its M28 switch
-- remains off when Nemesis handles production.
local parent = FactoryUnit
local control = import('/mods/nemesis-ai/lua/AI/NemesisControl.lua')
FactoryUnit = ClassUnit(parent) {
    OnStopBeingBuilt = function(self, builder, layer)
        local inherit = self.IsUpgrade and builder and builder.Army == self.Army
            and builder.NemesisAutoArmy == self.Army
        parent.OnStopBeingBuilt(self, builder, layer)
        if not self.Dead and self.Brain.BrainType == 'Human' and control.SetAuto(self, inherit == true) then
            -- CreateAltOrders checks for this stat in both layouts.
            self:UpdateStat('M28AutoCombat', 0)
        end
    end,

    PlayFxRollOffEnd = function(self)
        local unit = self.UnitBeingBuilt
        parent.PlayFxRollOffEnd(self)
        if self.Brain.BrainType == 'Human' then control.RolledOff(self, unit) end
    end,
}
