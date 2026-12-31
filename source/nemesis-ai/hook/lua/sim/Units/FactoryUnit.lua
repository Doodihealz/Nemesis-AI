-- Only one runtime owns events, AUTO controls, navigation and team state.
do
local standalone = true
for _, mod in (__active_mods or {}) do
    if mod.uid == '0d29f3a8-74a8-4458-ad1e-a1609bca6973' then standalone = false break end
end
if standalone then
-- FA Remastered: delegate combat output independently of the factory's own orders.
local M28UnitInfo = import('/mods/nemesis-ai/lua/AI/M28UnitInfo.lua')
local M28CombatUnits = categories.MOBILE * (categories.LAND + categories.AIR + categories.NAVAL)
    * (categories.DIRECTFIRE + categories.INDIRECTFIRE + categories.ANTIAIR
        + categories.ANTINAVY + categories.BOMBER + categories.GROUNDATTACK)
    - categories.COMMAND - categories.SUBCOMMANDER - categories.ENGINEER - categories.FIELDENGINEER
    - categories.SCOUT - categories.POD - M28UnitInfo.refCategoryTransport

local M28BaseFactory = FactoryUnit
FactoryUnit = ClassUnit(M28BaseFactory) {
    SetM28AutoCombat = function(self, enabled)
        self.M28AutoCombat = enabled
        self:UpdateStat('M28AutoCombat', enabled and 1 or 0)
    end,

    OnStopBeingBuilt = function(self, builder, layer)
        -- The base class clears IsUpgrade. Only a same-army upgrade keeps the setting.
        local inherit = self.IsUpgrade and builder and builder.Army == self.Army and builder.M28AutoCombat
        M28BaseFactory.OnStopBeingBuilt(self, builder, layer)
        if not self.Dead and self.Brain.BrainType == 'Human' and tonumber(ScenarioInfo.Options.M28CombinedArmy) == 1
            and EntityCategoryContains(M28UnitInfo.refCategoryFactory, self) then
            self:SetM28AutoCombat(inherit == true)
        end
    end,

    PlayFxRollOffEnd = function(self)
        -- The pad is clear now, including for aircraft and ships. Leave rally orders intact.
        local unit = self.UnitBeingBuilt
        M28BaseFactory.PlayFxRollOffEnd(self)
        if not self.M28AutoCombat or not self.Brain.M28AI or not unit or IsDestroyed(unit)
            or unit.Dead or unit.Army ~= self.Army or unit:GetFractionComplete() < 1 then
            return
        end

        -- An explicit false means the player has already taken this unit back.
        if unit.M28Active == nil and EntityCategoryContains(M28CombatUnits, unit) then
            unit.M28Active = true
            unit:UpdateStat('M28Active', 1)
            if unit.UnitId == 'urs0201' then
                M28UnitInfo.EnableLandWalkingForDestroyerOwnedByPlayer(unit)
            end
        end
    end,
}
end
end
