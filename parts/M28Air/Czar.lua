    -- A Czar is managed as a gunship, but is excluded from ordinary idle
    -- strikes. Commit a single owner's ready group before individual rallies.
    local CzarDispatch
    do
        local intel = import('/mods/nemesis-ai/lua/AI/NemesisIntel.lua')
        local function distance(a,b) return VDist2(a[1],a[3],b[1],b[3]) end
        local minimum = 4
        local function order(u)
            local orders=u[M28Orders.reftiLastOrders]
            return orders and orders[1]
        end
        local function ready(u,brain,hull)
            if not M28UnitInfo.IsUnitValid(u) or u:GetAIBrain()~=brain or u:GetFractionComplete()<1
                or not (M28Orders.bDontConsiderCombinedArmy or u.M28Active)
                or u[M28UnitInfo.refbSpecialMicroActive] or u[M28UnitInfo.refbProjectilesMeanShouldRefuel]
                or u:IsUnitState('Attached') or M28UnitInfo.GetUnitHealthPercent(u)<hull then return false end
            local fuel=u:GetFuelRatio()
            return fuel<0 or fuel>=0.6
        end

        local function emergency(brain,now)
            if now<(brain.NemesisScreenUntil or 0) then return true end
            local acu=brain:GetListOfUnits(categories.COMMAND,false)[1]
            if M28UnitInfo.IsUnitValid(acu) then
                if M28UnitInfo.GetUnitHealthPercent(acu)<0.6 then return true end
                for _,enemy in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryAirToGround,acu:GetPosition(),110,'Enemy') do
                    if intel.Visible(brain,enemy) then return true end
                end
            end
        end

        local function allowed(point,team)
            return M28Conditions.IsLocationInPlayableArea(point)
                and not M28Conditions.IsTargetNearActiveNukeTarget(point,team,65)
        end

        -- A start marker only narrows the search. An actual sighting of
        -- production, power or a strategic weapon is needed to launch.
        local function targetAt(brain,centre,assault)
            local assets=categories.STRUCTURE*(categories.FACTORY+categories.ENERGYPRODUCTION+
                categories.ARTILLERY+categories.NUKE+categories.EXPERIMENTAL)
            if assault then assets=assets+categories.COMMAND end
            local best,value
            for _,unit in brain:GetUnitsAroundPoint(assets,centre,105,'Enemy') do
                if intel.Visible(brain,unit) and not M28UnitInfo.IsUnitUnderwater(unit)
                    and not EntityCategoryContains(categories.UNTARGETABLE,unit.UnitId) then
                    local bp=unit:GetBlueprint()
                    local c=bp.CategoriesHash
                    local score=(bp.Economy.BuildCostMass or 0)*unit:GetFractionComplete()
                    if c.COMMAND then score=1000000
                    elseif c.EXPERIMENTAL then score=score+20000
                    elseif c.ENERGYPRODUCTION and c.TECH3 then score=score+6000
                    elseif c.FACTORY then score=score+1500 end
                    if score>=1200 and (not best or score>value) then best,value=unit,score end
                end
            end
            return best,value
        end

        local function objective(brain,team,sub,origin,n,cover,now)
            local from,cell=M28Map.GetClosestPlateauOrZeroAndZoneToPosition(origin)
            if not from or from<0 or not cell or cell<=0 then return end
            local best,value
            -- In threat units a T3 SAM is about 1600 and an ASF about 450.
            -- Budget the committed wing only, including up to four escorts per hull.
            local ground,air=n*6100,n*1050+math.min(cover,4*n)*450
            local function consider(pos,score)
                local rank=score/(1+distance(origin,pos)/600)
                if (value and rank<=value) or not allowed(pos,team) then return end
                local area,zone=M28Map.GetLandOrWaterZoneData(pos,true,team)
                if not area or not zone or area[M28Map.subrefbPacifistArea] or IsThereAAInZone(zone,false,ground,air) then return end
                local pl,z=M28Map.GetClosestPlateauOrZeroAndZoneToPosition(pos)
                if not pl or pl<0 or not z or z<=0
                    or DoesEnemyHaveAAThreatAlongPath(team,from,cell,pl,z,false,ground,air,false,sub) then return end
                best,value={pos[1],pos[2],pos[3]},rank
            end
            for army,start in M28Map.PlayerStartPoints do
                if IsEnemy(brain:GetArmyIndex(),army) then
                    local u,score=targetAt(brain,start,false)
                    if u then consider(u:GetPosition(),score) end
                end
            end
            -- A stale structure report grants movement to coordinates only.
            local book=brain.NemesisIntel
            if book then
                for _,r in book.rows do
                    if r.tag.static and (r.tag.role=='industry' or r.tag.role=='strategic')
                        and r.tag.tech>=3 and r.tag.value*r.progress>=1200 and now-r.when<=90 and IsEnemy(brain:GetArmyIndex(),r.army) then
                        consider({r.x,r.y,r.z},r.tag.value*r.progress)
                    end
                end
            end
            return best
        end

        -- Only take fit, uncommitted ASFs. The normal manager keeps the
        -- home reserve, assigned intercepts and every low-fuel aircraft.
        local function fighterCover(brain,free,busy,wing,now)
            local escorts={}
            for i,u in free do
                if EntityCategoryContains(categories.TECH3,u.UnitId) and not u.NemesisACUFlight
                    and ready(u,brain,0.85) then
                    local cmd=order(u)
                    local kind=cmd and cmd[M28Orders.subrefiOrderType]
                    if kind~=M28Orders.refiOrderIssueAttack and (kind~=M28Orders.refiOrderIssueGuard
                        or (wing and wing.active[cmd[M28Orders.subrefoOrderUnitTarget]])) then
                        table.insert(escorts,i)
                    end
                end
            end
            local count=table.getn(escorts)
            local reserve=now<(brain.NemesisAirUntil or 0) and 10 or 6
            local spare=math.max(0,count-math.max(reserve,math.ceil(count*0.35)))
            brain.NemesisCzarCover=spare
            brain.NemesisCzarCoverAt=now
            if not wing or now>=wing.expires or emergency(brain,now) then return end
            local n=table.getn(wing.units)
            for k=math.min(spare,4*n),1,-1 do
                local lead=wing.units[1+math.mod(k-1,n)]
                if ready(lead,brain,0.5) then
                    local u=table.remove(free,escorts[k])
                    local cmd=order(u)
                    if not cmd or cmd[M28Orders.subrefiOrderType]~=M28Orders.refiOrderIssueGuard
                        or cmd[M28Orders.subrefoOrderUnitTarget]~=lead or u:IsIdleState() then
                        M28Orders.IssueTrackedGuard(u,lead,false,'NemCzarCover',false)
                    end
                    table.insert(busy,u)
                end
            end
        end

        local function assemble(brain,team,free,wing)
            local units={}
            for _,u in free do
                if u.UnitId=='uaa0310' and (not wing or wing.active[u]) and ready(u,brain,wing and 0.5 or 0.75)
                    and allowed(u:GetPosition(),team) then
                    table.insert(units,u)
                end
            end
            if wing or not units[minimum] then return units end
            -- A lone returning hull at the head of the list must not
            -- prevent a group elsewhere from launching.
            for _,lead in units do
                local origin=lead:GetPosition()
                local group={}
                for _,u in units do
                    if distance(origin,u:GetPosition())<=175 then table.insert(group,u) end
                end
                if group[minimum] then return group end
            end
            return {}
        end

        local function commit(brain,team,sub,free,busy,wing,now)
            local cover=brain.NemesisCzarCover or 0
            if not wing and (not free[minimum] or now<(brain.NemesisCzarCheck or 0) or cover<minimum
                or now-(brain.NemesisCzarCoverAt or 0)>6) then return end
            if emergency(brain,now) then return end
            local units=assemble(brain,team,free,wing)
            local origin=units[1] and units[1]:GetPosition()
            local n=table.getn(units)
            if not wing then
                brain.NemesisCzarCheck=now+5
                if n<minimum then return end
                local point=objective(brain,team,sub,origin,n,cover,now)
                if not point then return end
                wing={point=point,expires=now+70+distance(origin,point)/6,initial=n}
            elseif now>=wing.expires or n<math.max(2,math.ceil(wing.initial*0.5))
                or not allowed(wing.point,team) then
                brain.NemesisCzarCheck=now+12
                return
            end
            local point=wing.point
            local gap=distance(origin,point)
            if not wing.best or gap<95 or gap<wing.best-5 then
                wing.best,wing.progress=gap,now
            elseif now-wing.progress>25 then
                brain.NemesisCzarCheck=now+12
                return
            end
            -- Focus the same visible asset until it falls. During a
            -- sighting gap fly to the last known point, never a hidden unit.
            local target=wing.target
            if not target or not intel.Visible(brain,target) or distance(point,target:GetPosition())>105 then
                target=targetAt(brain,point,true)
                wing.target=target
            end
            if (target and not allowed(target:GetPosition(),team)) or (not target and gap<35) then
                brain.NemesisCzarCheck=now+6
                return
            end
            local active={}
            for _,u in units do active[u]=true end
            wing.active,wing.units=active,units
            for i=table.getn(free),1,-1 do
                local u=free[i]
                if active[u] then
                    local cmd=order(u)
                    local kind=cmd and cmd[M28Orders.subrefiOrderType]
                    if target then
                        if kind~=M28Orders.refiOrderIssueAttack or cmd[M28Orders.subrefoOrderUnitTarget]~=target or u:IsIdleState() then
                            M28Orders.IssueTrackedAttack(u,target,false,'NemCzarKill',false)
                        end
                    elseif kind~=M28Orders.refiOrderIssueMove or not cmd[M28Orders.subreftOrderPosition]
                        or distance(point,cmd[M28Orders.subreftOrderPosition])>8 or u:IsIdleState() then
                        M28Orders.IssueTrackedMove(u,point,8,false,'NemCzarPush',false)
                    end
                    table.insert(busy,table.remove(free,i))
                end
            end
            return wing
        end

        CzarDispatch=function(team,sub,category,free,busy)
            local fighter=category==M28UnitInfo.refCategoryAirAA
            if not fighter and not EntityCategoryContains(category,'uaa0310') then return end
            local data=M28Team.tAirSubteamData[sub]
            local brains=data and data[M28Team.subreftoFriendlyM28Brains]
            if not brains or not DedicatedWing(sub) then return end
            for _,brain in brains do
                local wing=brain.NemesisCzarWing
                if wing or brain:GetCurrentUnits(categories.uaa0310)>=minimum then
                    if brain.NemesisPersonality~='nemesisai' or brain.NemesisFallback or brain.NemesisRetired or brain.M28IsDefeated or brain.M28Team~=team
                        or not Strategy.LandOwner(team,M28Team,M28Map,M28Overseer) then
                        brain.NemesisCzarWing=nil
                    elseif fighter then
                        fighterCover(brain,free,busy,wing,GetGameTimeSeconds())
                    else
                        brain.NemesisCzarWing=commit(brain,team,sub,free,busy,wing,GetGameTimeSeconds())
                    end
                end
            end
        end
    end
