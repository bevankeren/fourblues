-- ============================================================================
-- DUAL FACTION MODE ENGINE (PIRATE & MARINE | AUTO-DETECT + OVERRIDE)
-- ============================================================================
S._faction = {}

do
    local getActualPlayerFaction
    local getActiveFactionMode
    local isMarineMode
    local isPirateMode
    local shouldSkipMobForFaction
    local getFactionMobScoreAdjust
    local isSafeToExecuteEntity
    local canArrestDownedPiratePlayer
    local syncMarineTakedownSetting
    local getUnlockedShipOrderTier
    local getFactionTelemetry
    local findNearestFactionPrompt
    local countBountyTagsInInventory

    local cachedMods = {}
    local function getSharedFactionMod(name)
        if cachedMods[name] == false then return nil end
        if cachedMods[name] then return cachedMods[name] end
        local ok, mod = pcall(function()
            return require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("Shared"):WaitForChild(name))
        end)
        if ok and type(mod) == "table" then
            cachedMods[name] = mod
            return mod
        end
        cachedMods[name] = false
        return nil
    end

    local function formatComma(n)
        local num = math.floor(tonumber(n) or 0)
        local s = tostring(math.abs(num))
        local rev = s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
        return (num < 0 and "-" or "") .. rev
    end

    getActualPlayerFaction = function()
        local sd = getServerData()
        local f = sd.Faction or LocalPlayer:GetAttribute("Faction")
        if f == "Marine" or f == "Pirate" then
            S.faction.actual = f
            return f
        end
        S.faction.actual = tostring(f or "Civilian")
        return S.faction.actual
    end

    getActiveFactionMode = function()
        local actual = getActualPlayerFaction()
        local mode = S.faction.mode
        local resolved
        if mode == "Marine" then
            resolved = "Marine"
        elseif mode == "Pirate" then
            resolved = "Pirate"
        else
            resolved = (actual == "Marine") and "Marine" or "Pirate"
        end
        S.faction.resolved = resolved
        S.faction.status = (mode == "Auto (Detect)") and (resolved .. " (Auto)") or (resolved .. " (Manual)")
        return resolved
    end

    isMarineMode = function()
        return getActiveFactionMode() == "Marine"
    end

    isPirateMode = function()
        return getActiveFactionMode() == "Pirate"
    end

    shouldSkipMobForFaction = function(model, allowFactionMatch)
        if not model or allowFactionMatch == true then return false end
        if model:GetAttribute("QuestPrivateOwnerId") == LocalPlayer.UserId then
            return false
        end
        -- Never skip world/story bosses (e.g. Axe-Hand Morgan, Smoker) even in Marine mode
        if model:GetAttribute("BossFatigueMax") ~= nil
            or model:GetAttribute("BossBarOpen") == true
            or model:GetAttribute("BossShares") ~= nil then
            return false
        end
        if isMarineMode() and S.faction.skipFriendlyMarineMobs then
            local mFac = model:GetAttribute("Faction")
            if mFac == "Marine" then
                return true
            end
        end
        return false
    end

    getFactionMobScoreAdjust = function(model)
        if not model then return 0 end
        local mFac = model:GetAttribute("Faction")
        if isMarineMode() and S.faction.prioritizePirateMobs and mFac == "Pirate" then
            return -80
        elseif isPirateMode() and S.faction.prioritizeMarineMobs and mFac == "Marine" then
            return -80
        end
        return 0
    end

    isSafeToExecuteEntity = function(model)
        if not model or not model.Parent then return false end
        local plr = Players:GetPlayerFromCharacter(model)
        if not plr then
            return not shouldSkipMobForFaction(model, false)
        end
        if plr == LocalPlayer then return false end
        if isMarineMode() and S.faction.marineMisconductGuard then
            -- Prevent FriendlyMarineGrip (-1,500 Service Merit + Misconduct Strike)
            if plr:GetAttribute("Faction") == "Marine" then
                return false
            end
            -- Prevent LowLevelGrip (-750 Service Merit + Misconduct Strike)
            if API.IsGoaLevelGateBlocked(plr) then
                return false
            end
            local sd = getServerData()
            local myLvl = tonumber(sd.Level or LocalPlayer:GetAttribute("Level")) or 1
            local otherLvl = tonumber(plr:GetAttribute("Level")) or myLvl
            if (myLvl - otherLvl) >= 15 and otherLvl < 30 then
                return false
            end
        end
        return true
    end

    canArrestDownedPiratePlayer = function(model)
        if not isMarineMode() or not S.faction.autoArrestDownedPirates then return false end
        if not model or not model.Parent then return false end
        local st = model:GetAttribute("ServerState")
        if st ~= "Unconscious" and st ~= "KnockedDown" then return false end
        local plr = Players:GetPlayerFromCharacter(model)
        if not plr or plr == LocalPlayer then return false end
        if plr:GetAttribute("Faction") == "Marine" then return false end
        if plr:GetAttribute("InMarineOutpost") == true or LocalPlayer:GetAttribute("InMarineOutpost") == true then
            return false
        end
        if not isSafeToExecuteEntity(model) then return false end
        local jbc = getSharedFactionMod("JailBindingConfig")
        if jbc and type(jbc.IsJailTarget) == "function" then
            local ok, canJail = pcall(jbc.IsJailTarget, LocalPlayer, model)
            if ok and canJail == false and LocalPlayer:GetAttribute("MarineTakedownJail") == true then
                return false
            end
        end
        return true
    end

    syncMarineTakedownSetting = function(useJail)
        S.faction.marineTakedownJail = (useJail == true)
        local se = Remotes:FindFirstChild("SettingsEvent")
        if se and se:IsA("RemoteEvent") then
            pcall(function()
                se:FireServer("SaveSetting", "Marine Takedowns", useJail == true)
            end)
            return true
        end
        return false
    end

    getUnlockedShipOrderTier = function()
        local actual = getActualPlayerFaction()
        local sd = getServerData()
        local frr = getSharedFactionMod("FactionRankRewards")
        local tier = 0
        if actual == "Marine" then
            local standing = sd.FactionStanding or {}
            local highestTier = tonumber(standing.HighestTier or sd.FactionRankTier) or 1
            if frr and type(frr.PerkValue) == "function" then
                local ok, val = pcall(frr.PerkValue, "Marine", highestTier, "Orders")
                if ok and type(val) == "number" then tier = val end
            else
                if highestTier >= 14 then tier = 4
                elseif highestTier >= 10 then tier = 3
                elseif highestTier >= 6 then tier = 2
                elseif highestTier >= 2 then tier = 1 end
            end
            return tier, "Marine Rank: Seaman Recruit (Tier 2)"
        elseif actual == "Pirate" then
            local bounty = tonumber(sd.Bounty or LocalPlayer:GetAttribute("Bounty")) or 0
            local standing = sd.FactionStanding or {}
            local highestTier = tonumber(standing.HighestTier) or 1
            if bounty >= 600000 then highestTier = math.max(highestTier, 8)
            elseif bounty >= 100000 then highestTier = math.max(highestTier, 6)
            elseif bounty >= 15000 then highestTier = math.max(highestTier, 4)
            elseif bounty >= 1000 then highestTier = math.max(highestTier, 2) end
            if frr and type(frr.PerkValue) == "function" then
                local ok, val = pcall(frr.PerkValue, "Pirate", highestTier, "Orders")
                if ok and type(val) == "number" then tier = val end
            else
                if bounty >= 600000 then tier = 4
                elseif bounty >= 100000 then tier = 3
                elseif bounty >= 15000 then tier = 2
                elseif bounty >= 1000 then tier = 1 end
            end
            return tier, "Pirate Bounty: 1,000 (Wanted Rookie)"
        end
        return 0, "Join Pirate or Marine faction first"
    end

    countBountyTagsInInventory = function()
        local inv = ClientData and ClientData.Inventory
        if type(inv) ~= "table" or type(inv.Items) ~= "table" then return 0, 0 end
        local count, totalBounty = 0, 0
        for _, item in pairs(inv.Items) do
            if type(item) == "table" and item.Name == "BountyTag" then
                count = count + (tonumber(item.Amount) or 1)
                local b = type(item.MetaData) == "table" and tonumber(item.MetaData.BountyAtDeath) or 0
                totalBounty = totalBounty + b
            end
        end
        return count, totalBounty
    end

    findNearestFactionPrompt = function(folderName)
        local regs = Workspace:FindFirstChild("Map") and Workspace.Map:FindFirstChild("Regions")
        if not regs then return nil, nil, nil end
        local hrp = getHRP()
        local myPos = hrp and hrp.Position or Vector3.zero
        local bestPP, bestPos, bestRegion, bestD = nil, nil, nil, math.huge
        for _, reg in ipairs(regs:GetChildren()) do
            local ppRoot = reg:FindFirstChild("ProximityPrompts")
            local sub = ppRoot and ppRoot:FindFirstChild(folderName)
            if sub then
                for _, d in ipairs(sub:GetDescendants()) do
                    if d:IsA("ProximityPrompt") then
                        local pos = getModelPosition(d.Parent)
                        if pos then
                            local dist = (pos - myPos).Magnitude
                            if dist < bestD then
                                bestD = dist
                                bestPP = d
                                bestPos = pos
                                bestRegion = reg.Name
                            end
                        end
                    end
                end
            end
        end
        return bestPP, bestPos, bestRegion
    end

    getFactionTelemetry = function()
        local sd = getServerData()
        local mode = getActiveFactionMode()
        local actual = getActualPlayerFaction()
        local lvl = tonumber(sd.Level or LocalPlayer:GetAttribute("Level")) or 1
        local beli = tonumber(sd.Beli) or 0
        local orderTier, orderLockReason = getUnlockedShipOrderTier()
        local hmg = getSharedFactionMod("HakiMasterGate")
        local reqLvl = (hmg and tonumber(hmg.Level)) or 40
        local reqFee = (hmg and tonumber(hmg.Fee)) or 25000
        local reqBounty = (hmg and tonumber(hmg.Bounty)) or 15000
        local reqMarineRank = (hmg and tostring(hmg.MarineRank)) or "Warrant Officer"
        local tagsCount = select(1, countBountyTagsInInventory())

        if mode == "Marine" then
            local frp = sd.FactionRankProgress or {}
            local standing = sd.FactionStanding or {}
            local rankName = tostring(sd.FactionRankName or standing.DisplayName or "Chore Boy")
            local rankTier = tonumber(sd.FactionRankTier or standing.Tier) or 1
            local highestTier = tonumber(standing.HighestTier or rankTier) or rankTier
            local merit = tonumber(frp.ServiceMerit or standing.Value) or 0
            local nextName = tostring(frp.NextRankName or standing.NextName or "Max")
            local nextMerit = tonumber(frp.NextRankMerit or standing.NextValue) or 0
            local prog = frp.Progress or {}
            local strikes = tonumber(frp.ActiveMisconductStrikes) or 0

            local nextTasks = {}
            local nrp = frp.NextRankRequirementProgress
            if type(nrp) == "table" and type(nrp.Counters) == "table" then
                for _, c in ipairs(nrp.Counters) do
                    if type(c) == "table" and not c.Complete then
                        table.insert(nextTasks, string.format("%s %d/%d", tostring(c.DisplayName or c.Key), tonumber(c.Progress) or 0, tonumber(c.Amount) or 0))
                    end
                end
            end
            local taskStr = (#nextTasks > 0) and table.concat(nextTasks, " | ") or "Counters Met"

            local rankOk = (rankTier >= 8)
            local hakiGateLine = string.format(
                "Haki Gate: Lv %d/%d | %s (%d/8%s) | Beli %s/%s",
                lvl, reqLvl, reqMarineRank, rankTier, rankOk and " OK" or "",
                formatComma(beli), formatComma(reqFee)
            )

            local rp = getSharedFactionMod("RankPerks")
            local reqLv = (rp and type(rp.RequisitionLevel) == "function") and (select(2, pcall(rp.RequisitionLevel, "Marine", highestTier)) or 0) or 0
            local reqStr
            if type(reqLv) ~= "number" or reqLv < 1 then
                reqStr = "Requisition: Locked (Need Petty Officer Tier 5)"
            else
                local readyAt = tonumber(frp.RequisitionReadyAt) or 0
                local nowSrv = Workspace:GetServerTimeNow()
                if readyAt <= nowSrv then
                    reqStr = string.format("Requisition Tier %d: READY!", reqLv)
                else
                    local rem = math.max(0, math.floor(readyAt - nowSrv))
                    reqStr = string.format("Requisition Tier %d: CD %dh %dm", reqLv, math.floor(rem / 3600), math.floor((rem % 3600) / 60))
                end
            end

            local orderStr = (orderTier > 0)
                and string.format("Ship Orders: Tier 1-%d Open", orderTier)
                or ("Ship Orders: Locked (" .. orderLockReason .. ")")

            local recStr = (strikes > 0) and ("Misconduct Strikes: " .. strikes) or "Record: Clean"

            return {
                mode = mode,
                actual = actual,
                headerLine = string.format("Mode: %s | Account: %s | Tags: %d", S.faction.status, actual, tagsCount),
                progressLine = string.format(
                    "Rank: %s (T%d) | Merit: %s/%s -> %s\nNext: %s\n%s | %s | %s",
                    rankName, rankTier, formatComma(merit), formatComma(nextMerit), nextName,
                    taskStr, orderStr, reqStr, recStr
                ),
                hakiGateLine = hakiGateLine,
                orderTier = orderTier,
                orderLockReason = orderLockReason,
            }
        else
            local bounty = tonumber(sd.Bounty or LocalPlayer:GetAttribute("Bounty")) or 0
            local infamy = tonumber(sd.Infamy or LocalPlayer:GetAttribute("Infamy")) or 0
            local standing = (actual == "Pirate" and type(sd.FactionStanding) == "table") and sd.FactionStanding or nil
            local tierName, tierNum, nextName, nextVal, highestTier = "Small Fry", 1, "Wanted Rookie", 1000, 1
            if standing then
                tierName = tostring(standing.DisplayName or tierName)
                tierNum = tonumber(standing.Tier) or tierNum
                nextName = tostring(standing.NextName or nextName)
                nextVal = tonumber(standing.NextValue) or nextVal
                highestTier = tonumber(standing.HighestTier or tierNum) or tierNum
            else
                local frd = getSharedFactionMod("FactionRankData")
                if frd and type(frd.GetBountyTiers) == "function" then
                    local okT, tiers = pcall(frd.GetBountyTiers)
                    if okT and type(tiers) == "table" then
                        for i, t in ipairs(tiers) do
                            if bounty >= (tonumber(t.RequiredBounty) or 0) then
                                tierName = tostring(t.DisplayName or tierName)
                                tierNum = tonumber(t.Tier) or i
                                highestTier = tierNum
                                local nxt = tiers[i + 1]
                                if nxt then
                                    nextName = tostring(nxt.DisplayName or "Max")
                                    nextVal = tonumber(nxt.RequiredBounty) or nextVal
                                else
                                    nextName = "Max"
                                    nextVal = tonumber(t.RequiredBounty) or bounty
                                end
                            end
                        end
                    end
                end
            end

            local rp = getSharedFactionMod("RankPerks")
            local fencePct = (rp and type(rp.FenceBonusPercent) == "function") and (select(2, pcall(rp.FenceBonusPercent, "Pirate", highestTier)) or 0) or 0
            if type(fencePct) ~= "number" then fencePct = 0 end

            local hakiGateLine = string.format(
                "Haki Gate: Lv %d/%d | Bounty %s/%s%s | Beli %s/%s",
                lvl, reqLvl, formatComma(bounty), formatComma(reqBounty),
                (bounty >= reqBounty) and " OK" or "",
                formatComma(beli), formatComma(reqFee)
            )

            local orderStr = (orderTier > 0)
                and string.format("Ship Orders: Tier 1-%d Open", orderTier)
                or ("Ship Orders: Locked (" .. orderLockReason .. ")")

            return {
                mode = mode,
                actual = actual,
                headerLine = string.format("Mode: %s | Account: %s | Tags: %d", S.faction.status, actual, tagsCount),
                progressLine = string.format(
                    "Tier: %s (T%d) | Bounty: %s/%s -> %s | Infamy: %s\n%s | Fence Bonus: +%d%%",
                    tierName, tierNum, formatComma(bounty), formatComma(nextVal), nextName, formatComma(infamy),
                    orderStr, fencePct
                ),
                hakiGateLine = hakiGateLine,
                orderTier = orderTier,
                orderLockReason = orderLockReason,
            }
        end
    end

    function API.TurnInBountyTagsNow(forceFaction)
        local targetFac = forceFaction or getActiveFactionMode()
        local count, approx = countBountyTagsInInventory()
        if count <= 0 then
            if S.library then S.library:Notify("No Bounty Tags in inventory", 2.5) end
            return false, "No Bounty Tags"
        end
        local folder = (targetFac == "Marine") and "MarineEnlist" or "PirateInitiate"
        local pp, pos, reg = findNearestFactionPrompt(folder)
        if not pp or not pos then
            -- Fallback TP to Goa Kingdom where Cutlass Yara / Recruiter live so prompts stream in
            local fallbackPos = (targetFac == "Marine") and Vector3.new(-7746, 14, 738) or Vector3.new(-2122, 19, 18)
            moveToCFrame(CFrame.new(fallbackPos + Vector3.new(0, 4, 0)), true)
            task.wait(1.2)
            pp, pos, reg = findNearestFactionPrompt(folder)
        end
        if not pp or not pos then
            if S.library then S.library:Notify("Recruiter NPC (" .. folder .. ") not streamed — TP to Goa/Shells first", 3) end
            return false, "NPC not found"
        end
        moveToCFrame(CFrame.new(pos + Vector3.new(0, 3, 4)), true)
        task.wait(0.35)
        local pa = Remotes:FindFirstChild("ProximityAction")
        if pa and pa:IsA("RemoteEvent") then
            pcall(function() pa:FireServer("TurnInBountyTags", pp) end)
            if S.library then
                S.library:Notify(string.format("Turned in %d Bounty Tag(s) (~%s) at %s!", count, formatComma(approx), tostring(reg or folder)), 3)
            end
            return true
        end
        return false, "ProximityAction missing"
    end

    function API.ClaimRequisitionNow()
        if getActualPlayerFaction() ~= "Marine" then
            if S.library then S.library:Notify("Requisition Crates are Marine-only", 2.5) end
            return false, "Not Marine"
        end
        local sd = getServerData()
        local frp = sd.FactionRankProgress or {}
        local standing = sd.FactionStanding or {}
        local highestTier = tonumber(standing.HighestTier or sd.FactionRankTier) or 1
        local rp = getSharedFactionMod("RankPerks")
        local reqLv = (rp and type(rp.RequisitionLevel) == "function") and (select(2, pcall(rp.RequisitionLevel, "Marine", highestTier)) or 0) or 0
        if type(reqLv) ~= "number" or reqLv < 1 then
            if S.library then S.library:Notify("Need Marine Rank Petty Officer (Tier 5) for Requisition Crate", 3) end
            return false, "Rank too low"
        end
        local readyAt = tonumber(frp.RequisitionReadyAt) or 0
        local nowSrv = Workspace:GetServerTimeNow()
        if readyAt > nowSrv then
            local rem = math.floor(readyAt - nowSrv)
            if S.library then
                S.library:Notify(string.format("Requisition on CD: %dh %dm left", math.floor(rem / 3600), math.floor((rem % 3600) / 60)), 3)
            end
            return false, "Cooldown"
        end
        local pp, pos, reg = findNearestFactionPrompt("MarineEnlist")
        if not pp or not pos then
            moveToCFrame(CFrame.new(Vector3.new(-7746, 14, 738) + Vector3.new(0, 4, 0)), true)
            task.wait(1.2)
            pp, pos, reg = findNearestFactionPrompt("MarineEnlist")
        end
        if not pp or not pos then
            if S.library then S.library:Notify("Marine Recruiter not streamed — TP to Shells Town / Goa first", 3) end
            return false, "NPC not found"
        end
        moveToCFrame(CFrame.new(pos + Vector3.new(0, 3, 4)), true)
        task.wait(0.35)
        local pa = Remotes:FindFirstChild("ProximityAction")
        if pa and pa:IsA("RemoteEvent") then
            pcall(function() pa:FireServer("ClaimRequisition", pp) end)
            if S.library then
                S.library:Notify("Claimed Marine Requisition Crate (Tier " .. reqLv .. ") at " .. tostring(reg or "Marine Post") .. "!", 3)
            end
            return true
        end
        return false, "ProximityAction missing"
    end

    function API.ApplyFactionPreset(modeName)
        if modeName ~= "Auto (Detect)" and modeName ~= "Marine" and modeName ~= "Pirate" then
            modeName = "Auto (Detect)"
        end
        S.faction.mode = modeName
        local resolved = getActiveFactionMode()
        if resolved == "Marine" then
            S.faction.skipFriendlyMarineMobs = true
            S.faction.prioritizePirateMobs = true
            S.faction.marineMisconductGuard = true
            S.faction.prioritizeMarineMobs = false
            S.ship.boardingChoice = "Renown"
            if getActualPlayerFaction() == "Marine" then
                syncMarineTakedownSetting(S.faction.marineTakedownJail)
            end
        else
            S.faction.skipFriendlyMarineMobs = false
            S.faction.prioritizePirateMobs = false
            S.faction.autoArrestDownedPirates = false
        end
        if S.library then
            pcall(function()
                if S.library.Options and S.library.Options.FBFactionMode then
                    S.library.Options.FBFactionMode:SetValue(modeName)
                end
                if S.library.Toggles then
                    if S.library.Toggles.FBMarineSkipFriendly then S.library.Toggles.FBMarineSkipFriendly:SetValue(S.faction.skipFriendlyMarineMobs) end
                    if S.library.Toggles.FBMarinePrioPirate then S.library.Toggles.FBMarinePrioPirate:SetValue(S.faction.prioritizePirateMobs) end
                    if S.library.Toggles.FBMarineMisconductGuard then S.library.Toggles.FBMarineMisconductGuard:SetValue(S.faction.marineMisconductGuard) end
                    if S.library.Toggles.FBMarineAutoArrest then S.library.Toggles.FBMarineAutoArrest:SetValue(S.faction.autoArrestDownedPirates) end
                    if S.library.Toggles.FBPiratePrioMarine then S.library.Toggles.FBPiratePrioMarine:SetValue(S.faction.prioritizeMarineMobs) end
                end
                if S.library.Options and S.library.Options.FBShipChoice then
                    S.library.Options.FBShipChoice:SetValue(S.ship.boardingChoice)
                end
            end)
            S.library:Notify("Faction Mode -> " .. S.faction.status, 2.5)
        end
        return resolved
    end

    S._faction.getActual = getActualPlayerFaction
    S._faction.getActiveMode = getActiveFactionMode
    S._faction.isMarine = isMarineMode
    S._faction.isPirate = isPirateMode
    S._faction.shouldSkipMob = shouldSkipMobForFaction
    S._faction.mobScoreAdjust = getFactionMobScoreAdjust
    S._faction.isSafeToExecute = isSafeToExecuteEntity
    S._faction.canArrestDownedPirate = canArrestDownedPiratePlayer
    S._faction.syncTakedownSetting = syncMarineTakedownSetting
    S._faction.getUnlockedShipOrderTier = getUnlockedShipOrderTier
    S._faction.getTelemetry = getFactionTelemetry

    API.GetActiveFactionMode = getActiveFactionMode
    API.IsMarineMode = isMarineMode
    API.IsPirateMode = isPirateMode
    API.GetFactionTelemetry = getFactionTelemetry

    -- ========================================================================
    -- AUTO REPEATABLE COMMISSIONS (MARINE RANK & MERIT FARMER)
    -- ========================================================================
    local REPEATABLE_COMMISSIONS = {
        { quest = "Bandit Encampment", npc = "Captain Rocxerre", region = "Goa Kingdom", fallbackPos = Vector3.new(-1394, 53, -1154) },
        { quest = "Test Your Mettle",  npc = "Captain Rocxerre", region = "Goa Kingdom", fallbackPos = Vector3.new(-1394, 53, -1154) },
        { quest = "Bandit Stash",      npc = "Innkeeper Helena", region = "Goa Kingdom", fallbackPos = Vector3.new(-1057, 72, -1152) },
        { quest = "Bandit Presence",   npc = "Lookout Miro",     region = "Shells Town", fallbackPos = Vector3.new(-7746, 14, 738) },
        { quest = "Local Disruption",  npc = "Guard Tomas",      region = "Shells Town", fallbackPos = Vector3.new(-7746, 14, 738) },
    }
    local REPEATABLE_MAP = {}
    for _, entry in ipairs(REPEATABLE_COMMISSIONS) do
        REPEATABLE_MAP[entry.quest] = entry
    end

    local cachedMenuQuests = false
    local function getMenuQuestsMod()
        if cachedMenuQuests == false then
            local ok, m = pcall(function()
                return require(LocalPlayer.PlayerGui:WaitForChild("MainGui"):WaitForChild("Menu"):WaitForChild("Quests"))
            end)
            cachedMenuQuests = (ok and type(m) == "table") and m or nil
        end
        return cachedMenuQuests
    end

    local function findRepeatableNpcPrompt(entry)
        local regs = Workspace:FindFirstChild("Map") and Workspace.Map:FindFirstChild("Regions")
        local reg = regs and regs:FindFirstChild(entry.region)
        local ppRoot = reg and reg:FindFirstChild("ProximityPrompts")
        if ppRoot then
            for _, subName in ipairs({ "QuestNPCs", "NPCs", "VisitingTrainers", "Bosses" }) do
                local sub = ppRoot:FindFirstChild(subName)
                local npc = sub and sub:FindFirstChild(entry.npc)
                if npc then
                    local pp = npc:FindFirstChildWhichIsA("ProximityPrompt", true)
                    local pos = getModelPosition(npc)
                    if pp and pos then return npc, pp, pos end
                end
            end
        end
        return nil, nil, nil
    end

    local function getCommissionMarkerPos(qName, qData)
        local mq = getMenuQuestsMod()
        if mq and type(mq.GetObjectiveMarkerPosition) == "function" then
            local ok, pos = pcall(mq.GetObjectiveMarkerPosition, qName)
            if ok and typeof(pos) == "Vector3" then return pos end
        end
        if type(qData) == "table" and type(qData.Tasks) == "table" then
            for _, t in pairs(qData.Tasks) do
                if type(t) == "table" and not t.Complete and type(t.Markers) == "table" then
                    for _, mk in pairs(t.Markers) do
                        if typeof(mk) == "Vector3" then return mk
                        elseif type(mk) == "table" then
                            if typeof(mk.Position) == "Vector3" then return mk.Position end
                            if typeof(mk.TargetInstance) == "Instance" then
                                local p = getModelPosition(mk.TargetInstance)
                                if p then return p end
                            end
                        end
                    end
                end
            end
        end
        return nil
    end

    local function findCommissionMob(refPos)
        local ent = Workspace:FindFirstChild("Entities")
        local hrp = getHRP()
        if not ent or not hrp then return nil end
        local myId = LocalPlayer.UserId
        local best, bestScore = nil, math.huge
        for _, m in ipairs(ent:GetChildren()) do
            if isMobEntity(m) and (isEntityAlive(m) or isEntityDowned(m)) then
                local priv = m:GetAttribute("QuestPrivateOwnerId")
                if not (priv and priv ~= 0 and priv ~= myId) then
                    local mPos = getModelPosition(m)
                    if mPos then
                        if priv == myId then return m end
                        if not shouldSkipMobForFaction(m, false) then
                            local mt = tostring(m:GetAttribute("MobType") or ""):lower()
                            if not (mt:find("civilian") or mt:find("citizen") or mt:find("villager") or mt:find("wildhare") or mt:find("wilddeer") or mt:find("shorecrab")) then
                                local dRef = refPos and (mPos - refPos).Magnitude or (mPos - hrp.Position).Magnitude
                                if dRef <= 220 then
                                    local sc = dRef + getFactionMobScoreAdjust(m)
                                    if sc < bestScore then
                                        bestScore = sc
                                        best = m
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
        return best
    end

    local lastCommAcceptAt = 0
    local lastCommSkillAt = 0
    spawnLoop("AutoRepeatableCommissions", function()
        if not S.faction.autoRepeatable or S.story.enabled or S.ship.enabled or S.outpost.enabled or S.islandBoss.enabled then
            if S.faction.repeatableStatus ~= "Idle" then
                S.faction.repeatableStatus = "Idle"
            end
            task.wait(0.35)
            return
        end

        local char = getChar()
        local hrp = getHRP(char)
        local hum = getHum(char)
        if not char or not hrp or not hum or hum.Health <= 0 then
            S.faction.repeatableStatus = "Waiting for character..."
            task.wait(0.5)
            return
        end

        local sd = getServerData()
        local quests = sd.Quests or {}
        local cooldowns = quests.RepeatableCooldowns or {}
        local nowSrv = Workspace:GetServerTimeNow()
        local qe = Remotes:FindFirstChild("QuestEvent")
        local pa = Remotes:FindFirstChild("ProximityAction")
        local mq = getMenuQuestsMod()

        -- 1. Check if any tracked repeatable commission is active
        local activeName, activeData, activeEntry = nil, nil, nil
        for _, entry in ipairs(REPEATABLE_COMMISSIONS) do
            local qd = quests[entry.quest]
            if type(qd) == "table" then
                activeName, activeData, activeEntry = entry.quest, qd, entry
                break
            end
        end

        -- 2. If active & Claimable -> claim immediately (and TP to NPC if needed)
        if activeName and activeData then
            if activeData.Tracked == false and qe then
                pcall(function() qe:FireServer("Track", activeName, true) end)
            end
            local sum = activeData.TaskSummary or {}
            local isReady = activeData.Claimable == true
                or (tonumber(sum.Amount) and tonumber(sum.Amount) > 0 and (tonumber(sum.Progress) or 0) >= tonumber(sum.Amount))

            if isReady then
                S.faction.repeatableStatus = "Claiming: " .. activeName
                if mq and type(mq.ClaimQuestFromNPC) == "function" then
                    pcall(mq.ClaimQuestFromNPC, activeName)
                end
                if qe then
                    pcall(function() qe:FireServer("Claim", activeName) end)
                end
                task.wait(0.45)
                local checkQ = getServerData().Quests
                if not (checkQ and checkQ[activeName]) then
                    S.faction.repeatableClaimed = (S.faction.repeatableClaimed or 0) + 1
                    S.faction.repeatableStatus = "Claimed " .. activeName .. " (#" .. S.faction.repeatableClaimed .. ")"
                    task.wait(0.35)
                    return
                end
                -- Move to NPC and retry claim if server requires proximity
                local _, pp, npcPos = findRepeatableNpcPrompt(activeEntry)
                local dest = npcPos or activeEntry.fallbackPos
                if dest and (hrp.Position - dest).Magnitude > 14 then
                    moveToCFrame(CFrame.new(dest + Vector3.new(0, 3, 4)), true)
                    task.wait(0.6)
                end
                if mq and type(mq.ClaimQuestFromNPC) == "function" then
                    pcall(mq.ClaimQuestFromNPC, activeName)
                end
                if qe then pcall(function() qe:FireServer("Claim", activeName) end) end
                if pp and type(fireproximityprompt) == "function" then
                    pcall(fireproximityprompt, pp)
                end
                task.wait(0.6)
                return
            end

            -- 3. Active & In-Progress -> move to objective marker, interact/reach or under-farm mobs
            local mPos = getCommissionMarkerPos(activeName, activeData)
            if type(activeData.Tasks) == "table" and qe then
                for tName, t in pairs(activeData.Tasks) do
                    if type(t) == "table" and not t.Complete then
                        local tType = tostring(t.Type or "")
                        if tType == "ReachedLocation" and mPos then
                            S.faction.repeatableStatus = activeName .. ": Reaching spot..."
                            moveToCFrame(CFrame.new(mPos + Vector3.new(0, 3, 0)), true)
                            task.wait(0.25)
                            pcall(function() qe:FireServer("ReachedLocation", activeName, tName) end)
                            task.wait(0.4)
                            return
                        end
                    end
                end
            end

            -- Check nearby QuestProps prompt near marker first
            local qpFolder = Workspace:FindFirstChild("QuestProps")
            if qpFolder and mPos and type(fireproximityprompt) == "function" then
                for _, d in ipairs(qpFolder:GetDescendants()) do
                    if d:IsA("ProximityPrompt") and d.Enabled then
                        local p = getModelPosition(d.Parent)
                        if p and (p - mPos).Magnitude <= 100 then
                            S.faction.repeatableStatus = activeName .. ": Collecting prop..."
                            moveToCFrame(CFrame.new(p + Vector3.new(0, 2.5, 2)), true)
                            task.wait(0.2)
                            pcall(fireproximityprompt, d)
                            task.wait(0.45)
                            return
                        end
                    end
                end
            end

            local mob = findCommissionMob(mPos)
            if not mob and mPos and (hrp.Position - mPos).Magnitude > 30 then
                S.faction.repeatableStatus = activeName .. ": Moving to area..."
                moveToCFrame(CFrame.new(mPos + Vector3.new(0, 6, 0)), true)
                task.wait(0.5)
                mob = findCommissionMob(mPos)
            end

            if mob and mob.Parent then
                local mobPos = getModelPosition(mob)
                if mobPos then
                    if mob:GetAttribute("ServerState") == "Unconscious" then
                        S.faction.repeatableStatus = activeName .. ": Executing..."
                        moveToCFrame(CFrame.new(mobPos + Vector3.new(0, 2.2, 2.0)), true)
                        fireCharRemote("Execute")
                        task.wait(0.2)
                        return
                    end
                    S.faction.repeatableStatus = string.format("%s (%s/%s)", activeName, tostring(sum.Progress or 0), tostring(sum.Amount or 1))
                    if S._ensureWeaponEquipped then pcall(S._ensureWeaponEquipped, char) end
                    local belowCF = CFrame.lookAt(mobPos - Vector3.new(0, 8.2, 0), mobPos, -Vector3.zAxis)
                    hrp.AssemblyLinearVelocity = Vector3.zero
                    hrp.AssemblyAngularVelocity = Vector3.zero
                    hrp.CFrame = belowCF
                    if S.farm.fastM1 and S._fastM1 then
                        S._fastM1.markCombat(0.45)
                        S._fastM1.firePulse(char)
                    else
                        local equipped = char:GetAttribute("Equipped") == true
                        if equipped then
                            fireCharRemote("Toolbar", "Attack", true, false, false)
                            task.wait(0.05)
                            fireCharRemote("Toolbar", "M1", false)
                        else
                            fireCharRemote("Attack", true, false, false, nil, false, nil, nil)
                            task.wait(0.05)
                            fireCharRemote("Attack", false)
                        end
                    end
                    if os.clock() - lastCommSkillAt >= 1.5 and S._useSkills then
                        lastCommSkillAt = os.clock()
                        pcall(S._useSkills)
                    end
                    task.wait(S.farm.fastM1 and 0.04 or 0.1)
                    return
                end
            end

            S.faction.repeatableStatus = activeName .. ": Waiting target..."
            task.wait(0.45)
            return
        end

        -- 4. No active commission -> pick next off-cooldown commission & accept via RepeatableQuestStart
        local chosen = nil
        local soonestCd = math.huge
        for _, entry in ipairs(REPEATABLE_COMMISSIONS) do
            local cdEnd = tonumber(cooldowns[entry.quest]) or 0
            if cdEnd <= nowSrv then
                chosen = entry
                break
            else
                soonestCd = math.min(soonestCd, cdEnd - nowSrv)
            end
        end

        if not chosen then
            local rem = math.max(1, math.floor(soonestCd))
            S.faction.repeatableStatus = string.format("All on CD (next in %dm %ds)", math.floor(rem / 60), rem % 60)
            task.wait(2.0)
            return
        end

        local _, pp, npcPos = findRepeatableNpcPrompt(chosen)
        if not pp or not npcPos then
            S.faction.repeatableStatus = "TP -> " .. chosen.npc .. " (" .. chosen.region .. ")"
            moveToCFrame(CFrame.new(chosen.fallbackPos + Vector3.new(0, 4, 4)), true)
            task.wait(1.3)
            _, pp, npcPos = findRepeatableNpcPrompt(chosen)
        end

        if pp and npcPos then
            if (hrp.Position - npcPos).Magnitude > 14 then
                moveToCFrame(CFrame.new(npcPos + Vector3.new(0, 3, 4), npcPos), true)
                task.wait(0.3)
            end
            if pa and (os.clock() - lastCommAcceptAt >= 1.8) then
                lastCommAcceptAt = os.clock()
                S.faction.repeatableStatus = "Accepting: " .. chosen.quest
                pcall(function() pa:FireServer("RepeatableQuestStart", pp, chosen.quest) end)
                task.wait(0.8)
            else
                task.wait(0.3)
            end
        else
            S.faction.repeatableStatus = "Waiting NPC: " .. chosen.npc
            task.wait(1.2)
        end
    end)
end

local function getAvailableMobTypes()
    local seen, list = {}, {}
    local ent = Workspace:FindFirstChild("Entities")
    if ent then
        for _, m in ipairs(ent:GetChildren()) do
            if isMobEntity(m) then
                local mt = m:GetAttribute("MobType") or m.Name
                if not seen[mt] then
                    seen[mt] = true
                    table.insert(list, mt)
                end
            end
        end
    end
    table.sort(list)
    if #list == 0 then
        list = { "GoaThug", "GoaFarmlandPirate", "BanditBrute", "PlayerNPC" }
    end
    return list
end

local function getRegionList()
    local list = {}
    local regions = Workspace:FindFirstChild("Map") and Workspace.Map:FindFirstChild("Regions")
    if regions then
        for _, r in ipairs(regions:GetChildren()) do
            table.insert(list, r.Name)
        end
    end
    table.sort(list)
    return list
end

local function getRegionPosition(regionName)
    local regions = Workspace:FindFirstChild("Map") and Workspace.Map:FindFirstChild("Regions")
    local r = regions and regions:FindFirstChild(regionName)
    return r and getModelPosition(r) or nil
end

local function getQuestNPCList()
    local list = {}
    local regions = Workspace:FindFirstChild("Map") and Workspace.Map:FindFirstChild("Regions")
    if regions then
        for _, r in ipairs(regions:GetChildren()) do
            local pp = r:FindFirstChild("ProximityPrompts")
            local qn = pp and pp:FindFirstChild("QuestNPCs")
            if qn then
                for _, npc in ipairs(qn:GetChildren()) do
                    table.insert(list, r.Name .. " | " .. npc.Name)
                end
            end
        end
    end
    table.sort(list)
    return list
end

local function findQuestNPC(entry)
    if type(entry) ~= "string" then return nil end
    local regionName, npcName = entry:match("^(.-) | (.+)$")
    if not regionName or not npcName then return nil end
    local regions = Workspace:FindFirstChild("Map") and Workspace.Map:FindFirstChild("Regions")
    local r = regions and regions:FindFirstChild(regionName)
    local pp = r and r:FindFirstChild("ProximityPrompts")
    local qn = pp and pp:FindFirstChild("QuestNPCs")
    return qn and qn:FindFirstChild(npcName) or nil
end

local function getFastTravelDests()
    local list = {}
    local ft = LocalPlayer.PlayerGui:FindFirstChild("FastTravel")
    local cont = ft and ft:FindFirstChild("Container", true)
    if cont then
        for _, ch in ipairs(cont:GetChildren()) do
            if ch:IsA("GuiButton") then
                table.insert(list, ch.Name)
            end
        end
    end
    table.sort(list)
    if #list == 0 then
        list = { "Spawn Island", "Alabasta", "Marine Outpost", "Skypiea", "Thriller Bark" }
    end
    return list
end

local function getQuestTargetPosition()
    local sd = getServerData()
    local quests = sd.Quests
    if type(quests) ~= "table" then return nil, nil end
    for qName, qData in pairs(quests) do
        if type(qData) == "table" and qName ~= "CompletedQuests" and qName ~= "RepeatableCooldowns" then
            if qData.Tracked and qData.ActiveTask and type(qData.Tasks) == "table" then
                local taskData = qData.Tasks[qData.ActiveTask]
                if taskData and type(taskData.Markers) == "table" and taskData.Markers[1] then
                    local mk = taskData.Markers[1]
                    local vec = parseVector3(mk.Position)
                    if vec then
                        return vec, qName
                    elseif typeof(mk.TargetInstance) == "Instance" then
                        local pos = getModelPosition(mk.TargetInstance)
                        if pos then return pos, qName end
                    end
                end
            end
        end
    end
    return nil, nil
end

local function isBossEntity(m)
    if not m or not isMobEntity(m) then return false end
    if m:GetAttribute("BossFatigueMax") ~= nil or m:GetAttribute("BossShares") ~= nil then
        return true
    end
    local mt = tostring(m:GetAttribute("MobType") or ""):lower()
    local nm = tostring(m.Name or ""):lower()
    local ti = tostring(m:GetAttribute("Title") or ""):lower()
    local ig = tostring(m:GetAttribute("IngameName") or ""):lower()
    if mt:find("boss") or nm:find("boss") or ti:find("boss") or mt:find("stylemaster")
        or mt:find("banditking") or mt:find("incidious") or mt:find("axe hand") or mt:find("arlong")
        or mt:find("smoker") or mt:find("crocodile") or mt:find("warlord") or mt:find("priest")
        or ig:find("morgan") or ig:find("arlong") or ig:find("smoker") or ig:find("kesh")
        or ig:find("bandit king") or ig:find("white hunter") or ig:find("last blade")
        or ig:find("incidious") or ig:find("crocodile") or ig:find("hassan")
        or ig:find("velis") or ig:find("harrow") or ig:find("enel") or ig:find("moria") then
        return true
    end
    return false
end

local function getAvailableBosses()
    local list, seen = { "Any Nearest Boss" }, {}
    local ent = Workspace:FindFirstChild("Entities")
    if ent then
        for _, m in ipairs(ent:GetChildren()) do
            if isBossEntity(m) and isEntityAlive(m) then
                local label = tostring(m:GetAttribute("IngameName") or m:GetAttribute("MobType") or m.Name)
                if not seen[label] then
                    seen[label] = true
                    table.insert(list, label)
                end
            end
        end
    end
    return list
end

local isForeignPrivateMob
do
    local cachedInitiationIsolation = nil
    local function getInitiationIsolationModule()
        if cachedInitiationIsolation == false then return nil end
        if cachedInitiationIsolation then return cachedInitiationIsolation end
        local ok, mod = pcall(function()
            return require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("Shared"):WaitForChild("InitiationIsolation"))
        end)
        if ok and type(mod) == "table" then
            cachedInitiationIsolation = mod
            return mod
        end
        cachedInitiationIsolation = false
        return nil
    end

    isForeignPrivateMob = function(m)
        if not m then return false end
        local priv = m:GetAttribute("QuestPrivateOwnerId")
        if not priv or priv == 0 or priv == LocalPlayer.UserId then
            return false
        end
        local iso = getInitiationIsolationModule()
        if iso and type(iso.IsForeignNpc) == "function" then
            local ok, res = pcall(iso.IsForeignNpc, LocalPlayer, m)
            if ok then return res == true end
        end
        if m:GetAttribute("QuestPrivateSolo") == true then return true end
        local myParty = LocalPlayer:GetAttribute("PartyId")
        local ownerPlr = Players:GetPlayerByUserId(priv)
        if myParty ~= nil and ownerPlr and ownerPlr:GetAttribute("PartyId") == myParty then
            return false
        end
        return true
    end
end

local function findFarmTarget()
    local hrp = getHRP()
    if not hrp then return nil end
    local ent = Workspace:FindFirstChild("Entities")
    if not ent then return nil end

    local best, bestScore = nil, math.huge
    local myId = LocalPlayer.UserId
    local bossPriority = S.farm.autoBoss == true
    local mode = bossPriority and "Bosses Only" or S.farm.mode
    local qPos = (mode == "Quest Target") and getQuestTargetPosition() or nil
    local maxRange = S.farm.maxRange or 50
    local enforceRange = (not bossPriority) and (mode == "Nearest Mob" or mode == "Specific Mob") and (maxRange < 1500)

    for _, m in ipairs(ent:GetChildren()) do
        if isMobEntity(m) and isEntityAlive(m) then
            local priv = m:GetAttribute("QuestPrivateOwnerId")
            local skip = false
            if S.farm.ignoreOthersPrivate and isForeignPrivateMob(m) then
                skip = true
            end
            if not skip and mode ~= "Specific Mob" and mode ~= "Bosses Only" and S._faction.shouldSkipMob(m, false) then
                skip = true
            end
            if not skip and mode == "Specific Mob" and S.farm.specificMob ~= "" then
                local mt = m:GetAttribute("MobType") or m.Name
                if mt ~= S.farm.specificMob then
                    skip = true
                end
            elseif not skip and mode == "Bosses Only" then
                if not isBossEntity(m) then
                    skip = true
                elseif bossPriority and S.farm.specificBoss and S.farm.specificBoss ~= "" and S.farm.specificBoss ~= "Any Nearest Boss" then
                    local label = tostring(m:GetAttribute("IngameName") or m:GetAttribute("MobType") or m.Name)
                    if label ~= S.farm.specificBoss then
                        skip = true
                    end
                end
            end

            if not skip then
                local mPos = getModelPosition(m)
                if mPos then
                    local dist = (mPos - hrp.Position).Magnitude
                    if enforceRange and dist > maxRange then
                        skip = true
                    end
                    if not skip then
                        local score = dist + S._faction.mobScoreAdjust(m)
                        if S.farm.prioritizeOwnPrivate and priv == myId then
                            score = score - 10000
                        end
                        if mode == "Quest Target" and qPos then
                            score = (mPos - qPos).Magnitude + S._faction.mobScoreAdjust(m) + (priv == myId and -10000 or 0)
                        end
                        if score < bestScore then
                            bestScore = score
                            best = m
                        end
                    end
                end
            end
        end
    end
    return best
end

-- ============================================================================
-- UNIFIED COMBAT & AUTO FARM / BOSS LOOP (SHARED POSITION & COMBAT SETTINGS)
-- ============================================================================
local currentFarmTarget = nil
local lastSkillCastAt = 0
local bossMissingSince = nil
local bossHopRequested = false

local function computeFarmTargetCF(target)
    if not target or not target.Parent then return nil end
    local tHrp = target:FindFirstChild("HumanoidRootPart")
    local tPos = tHrp and tHrp.Position or getModelPosition(target)
    if not tPos then return nil end

    local d = S.farm.distance or 8
    local lookDir = tHrp and tHrp.CFrame.LookVector or Vector3.zAxis
    local horiz = Vector3.new(lookDir.X, 0, lookDir.Z)
    local dir = horiz.Magnitude > 0.01 and horiz.Unit or Vector3.zAxis
    local goalPos
    if S.farm.positionMode == "Above" then
        goalPos = tPos + Vector3.new(0, d, 0)
        return CFrame.lookAt(goalPos, tPos, dir)
    elseif S.farm.positionMode == "Below" then
        goalPos = tPos + Vector3.new(0, -d, 0)
        return CFrame.lookAt(goalPos, tPos, -dir)
    else
        goalPos = tPos - dir * d
        return CFrame.lookAt(goalPos, Vector3.new(tPos.X, goalPos.Y, tPos.Z))
    end
end

local function useToolbarSkills()
    local inv = ClientData and ClientData.Inventory
    if not inv or type(inv.Toolbar) ~= "table" or type(inv.Items) ~= "table" then return end
    local tbRemote = getCharRemote("Toolbar")
    if not tbRemote then return end

    for _, itemId in pairs(inv.Toolbar) do
        if type(itemId) == "string" then
            local item = inv.Items[itemId]
            if type(item) == "table" and item.Type == "Skill" then
                pcall(function()
                    tbRemote:FireServer("Equip", itemId, false, nil, false, false)
                    task.wait(0.06)
                    tbRemote:FireServer("Released", itemId, false)
                end)
                task.wait(0.1)
            end
        end
    end

    local sd = getServerData()
    if sd.Mastery and sd.Mastery.Fruit then
        for _, key in ipairs({ "Z", "X", "C" }) do
            pcall(function()
                tbRemote:FireServer("FruitKey", key, "Tap", false, nil, false)
            end)
        end
    end
end

-- Shared weapon-unsheathe helper (checks WeaponInHand + 1.5s cooldown so it NEVER toggles sheathe/unsheathe!)
S._lastWeaponToggleAt = 0
function S._ensureWeaponEquipped(char)
    if not char then return end
    if char:GetAttribute("WeaponInHand") == true then return end
    if os.clock() - (S._lastWeaponToggleAt or 0) < 1.5 then return end
    local inv = ClientData and ClientData.Inventory
    local eq = inv and inv.Equipment
    if eq and (eq.Weapon1 or eq.Weapon2 or eq.Weapon3) then
        S._lastWeaponToggleAt = os.clock()
        fireCharRemote("Weapon")
        task.wait(0.18)
    end
end

-- Fast M1 (Zero-Gap Chaining): removes blocking M1 wait & chains instantly on ServerState -> Idle
do
    local fm = {
        lastPulseAt = 0,
        inCombatUntil = 0,
        lmbHeld = false,
        charConn = nil,
    }
    S._fastM1 = fm

    local function isReadyState(st)
        return st == nil or st == "Idle" or st == "Sprinting" or st == "Dashing"
    end

    function fm.markCombat(duration)
        local untilAt = os.clock() + (duration or 0.45)
        if untilAt > fm.inCombatUntil then
            fm.inCombatUntil = untilAt
        end
    end

    function fm.firePulse(char, minGap)
        char = char or getChar()
        if not char then return false end
        local now = os.clock()
        if (now - fm.lastPulseAt) < (minGap or 0.035) then
            return false
        end
        if now < (S.parry.parryingUntil or 0) then
            return false
        end
        local hum = getHum(char)
        if not hum or hum.Health <= 0 then return false end
        local st = char:GetAttribute("ServerState")
        if not isReadyState(st) then return false end

        fm.lastPulseAt = now
        local equipped = char:GetAttribute("Equipped") == true
        if equipped then
            fireCharRemote("Toolbar", "Attack", true, false, false)
            task.delay(0.02, function()
                if S.live and not S.unloading and E.FourBluesLoadEpoch == loadEpoch then
                    fireCharRemote("Toolbar", "M1", false)
                end
            end)
        else
            fireCharRemote("Attack", true, false, false, nil, false, nil, nil)
            task.delay(0.02, function()
                if S.live and not S.unloading and E.FourBluesLoadEpoch == loadEpoch then
                    fireCharRemote("Attack", false)
                end
            end)
        end
        return true
    end

    local function shouldAutoChain(char)
        if not (S.live and not S.unloading and E.FourBluesLoadEpoch == loadEpoch and S.farm.fastM1) then
            return false
        end
        if S.farm.healingNow then
            return false
        end
        local now = os.clock()
        if now < (S.parry.parryingUntil or 0) then
            return false
        end
        if S.farm.autoM1 and now <= fm.inCombatUntil then
            return true
        end
        if fm.lmbHeld then
            if not UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) then
                fm.lmbHeld = false
                return false
            end
            if UserInputService:GetFocusedTextBox() ~= nil then
                return false
            end
            if char and char:GetAttribute("FishingReeling") == true then
                return false
            end
            if S.fishing and S.fishing.enabled then
                return false
            end
            return true
        end
        return false
    end

    local function attachCharWatcher(char)
        if fm.charConn then
            pcall(function() fm.charConn:Disconnect() end)
            fm.charConn = nil
        end
        if not char then return end
        fm.charConn = addConn(char:GetAttributeChangedSignal("ServerState"):Connect(function()
            if not shouldAutoChain(char) then return end
            local st = char:GetAttribute("ServerState")
            if isReadyState(st) then
                fm.firePulse(char, 0.035)
            end
        end))
    end

    addConn(UserInputService.InputBegan:Connect(function(input, gameProcessed)
        if not S.live or S.unloading then return end
        if input.UserInputType == Enum.UserInputType.MouseButton1 then
            if not gameProcessed and UserInputService:GetFocusedTextBox() == nil then
                fm.lmbHeld = true
                -- Let the game's own InputHandler send the initial click cleanly
                fm.lastPulseAt = os.clock()
            end
        end
    end))

    addConn(UserInputService.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 then
            fm.lmbHeld = false
        end
    end))

    addConn(UserInputService.WindowFocusReleased:Connect(function()
        fm.lmbHeld = false
    end))

    if LocalPlayer.Character then
        attachCharWatcher(LocalPlayer.Character)
    end
    addConn(LocalPlayer.CharacterAdded:Connect(function(char)
        fm.lmbHeld = false
        attachCharWatcher(char)
    end))

    spawnLoop("FastM1Chain", function()
        local char = getChar()
        if shouldAutoChain(char) then
            if char and isReadyState(char:GetAttribute("ServerState")) then
                -- Fallback poll uses 0.14s guard so we don't spam during server RTT
                fm.firePulse(char, 0.14)
            end
            task.wait(0.04)
        else
            task.wait(0.15)
        end
    end)
end

-- Network-Ownership InstaKill: only triggers when local client owns the mob assembly & HP% <= threshold
do
    local ik = {
        kills = 0,
        ownedNearby = 0,
        totalNearby = 0,
        status = "Off",
        lastSimPulseAt = 0,
        lastKillAt = setmetatable({}, { __mode = "k" }),
        highlights = {},
    }
    S._instaKill = ik

    local OWNED_FILL = Color3.fromRGB(0, 255, 110)
    local OWNED_OUTLINE = Color3.fromRGB(0, 255, 110)
    local UNOWNED_FILL = Color3.fromRGB(255, 40, 40)
    local UNOWNED_OUTLINE = Color3.fromRGB(255, 20, 20)

    function ik.clearHighlights()
        for mob, hl in pairs(ik.highlights) do
            pcall(function()
                if hl and hl.Parent then hl:Destroy() end
            end)
            ik.highlights[mob] = nil
        end
    end

    local function syncHighlights(entries)
        if not S.farm.viewNetOwner then
            if next(ik.highlights) ~= nil then
                ik.clearHighlights()
            end
            return
        end

        -- Prioritize owned mobs first, then nearest mobs, capped at 24 to stay safely under Roblox's 31 Highlight limit
        table.sort(entries, function(a, b)
            if a.owned ~= b.owned then return a.owned end
            return a.dist < b.dist
        end)

        local active = {}
        local limit = math.min(#entries, 24)
        for i = 1, limit do
            local e = entries[i]
            local mob = e.mob
            active[mob] = true
            local hl = ik.highlights[mob]
            if not hl or not hl.Parent or hl.Adornee ~= mob then
                if hl then pcall(function() hl:Destroy() end) end
                local okNew, newHl = pcall(function()
                    local h = Instance.new("Highlight")
                    h.Name = "BeverlyNetOwnerHL"
                    h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
                    h.OutlineTransparency = 0
                    h.Adornee = mob
                    h.Parent = mob
                    return h
                end)
                if okNew and newHl then
                    ik.highlights[mob] = newHl
                    hl = newHl
                else
                    hl = nil
                end
            end
            if hl then
                if e.owned then
                    hl.FillColor = OWNED_FILL
                    hl.OutlineColor = OWNED_OUTLINE
                    hl.FillTransparency = 0.65
                else
                    hl.FillColor = UNOWNED_FILL
                    hl.OutlineColor = UNOWNED_OUTLINE
                    hl.FillTransparency = 0.80
                end
                hl.Enabled = true
            end
        end

        for mob, hl in pairs(ik.highlights) do
            if not active[mob] or not mob.Parent then
                pcall(function()
                    if hl and hl.Parent then hl:Destroy() end
                end)
                ik.highlights[mob] = nil
            end
        end
    end

    local hasNetOwner = type(isnetworkowner) == "function"
    local hasSetHidden = type(sethiddenproperty) == "function"
    local hasSetSim = type(setsimulationradius) == "function"

    local function claimSimulationRadius()
        if not (S.live and not S.unloading and S.farm.instaKill) then return end
        local now = os.clock()
        if (now - ik.lastSimPulseAt) < 0.25 then return end
        ik.lastSimPulseAt = now
        if hasSetHidden then
            pcall(sethiddenproperty, LocalPlayer, "SimulationRadius", 1000)
        end
        if hasSetSim then
            pcall(setsimulationradius, 1000, 1000)
        end
    end

    function ik.isOwned(mob)
        if not hasNetOwner or not mob or not mob.Parent then return false end
        local part = mob:FindFirstChild("HumanoidRootPart")
            or mob.PrimaryPart
            or mob:FindFirstChild("Torso")
            or mob:FindFirstChild("UpperTorso")
            or mob:FindFirstChild("Head")
        if not (part and part:IsA("BasePart") and not part.Anchored) then
            return false
        end
        local ok, owned = pcall(isnetworkowner, part)
        return ok and owned == true
    end

    local function executeKillAction(mob, hrp, hum)
        local method = tostring(S.farm.instaKillMethod or "Health (0)")
        local voidY = (tonumber(Workspace.FallenPartsDestroyHeight) or -5000) - 150

        if method == "Void (-5000)" then
            if hrp and hrp.Parent then
                pcall(function()
                    hrp.AssemblyLinearVelocity = Vector3.new(0, -1000, 0)
                    hrp.CFrame = CFrame.new(hrp.Position.X, voidY, hrp.Position.Z)
                end)
            end
        elseif method == "Hybrid (Health + Void)" then
            pcall(function()
                hum.Health = 0
                hum:ChangeState(Enum.HumanoidStateType.Dead)
            end)
            task.delay(0.25, function()
                if not (S.live and not S.unloading and E.FourBluesLoadEpoch == loadEpoch and S.farm.instaKill) then return end
                if mob and mob.Parent and hrp and hrp.Parent and isEntityAlive(mob) and ik.isOwned(mob) then
                    pcall(function()
                        hrp.AssemblyLinearVelocity = Vector3.new(0, -1000, 0)
                        hrp.CFrame = CFrame.new(hrp.Position.X, voidY, hrp.Position.Z)
                    end)
                end
            end)
        else
            pcall(function()
                hum.Health = 0
                hum:ChangeState(Enum.HumanoidStateType.Dead)
            end)
        end
    end

    function ik.tryKill(mob)
        if not (S.live and not S.unloading and S.farm.instaKill) then return false end
        if not mob or not mob.Parent then return false end
        if not isMobEntity(mob) or not isEntityAlive(mob) then return false end
        if S.farm.ignoreOthersPrivate and isForeignPrivateMob(mob) then return false end
        if S._faction and S._faction.shouldSkipMob and S._faction.shouldSkipMob(mob, false) then return false end

        local hum = mob:FindFirstChildOfClass("Humanoid")
        local hrp = mob:FindFirstChild("HumanoidRootPart") or mob.PrimaryPart
        if not (hum and hrp and hum.MaxHealth > 0 and hum.Health > 0) then return false end

        local thresh = math.clamp(tonumber(S.farm.instaKillThreshold) or 80, 1, 100)
        local hpPct = (hum.Health / hum.MaxHealth) * 100
        if thresh < 100 then
            if hpPct > thresh or hum.Health >= hum.MaxHealth then
                return false
            end
        end

        if not ik.isOwned(mob) then
            return false
        end

        local now = os.clock()
        if (now - (ik.lastKillAt[mob] or 0)) < 0.45 then
            return false
        end
        ik.lastKillAt[mob] = now

        executeKillAction(mob, hrp, hum)
        ik.kills = ik.kills + 1
        ik.status = "Killed " .. tostring(mob:GetAttribute("IngameName") or mob:GetAttribute("MobType") or mob.Name)
        return true
    end

    addConn(RunService.Heartbeat:Connect(function()
        if S.farm.instaKill then
            claimSimulationRadius()
        end
    end))

    spawnLoop("InstaKillLoop", function()
        if not S.farm.instaKill and not S.farm.viewNetOwner then
            if next(ik.highlights) ~= nil then
                ik.clearHighlights()
            end
            ik.status = "Off"
            ik.ownedNearby = 0
            ik.totalNearby = 0
            task.wait(0.4)
            return
        end

        if not hasNetOwner then
            ik.clearHighlights()
            ik.status = "No isnetworkowner API"
            task.wait(1.0)
            return
        end

        local myHrp = getHRP()
        local ent = Workspace:FindFirstChild("Entities")
        if not (myHrp and ent) then
            ik.clearHighlights()
            ik.status = "Waiting character"
            task.wait(0.3)
            return
        end

        local range = math.max(20, tonumber(S.farm.instaKillRange) or 150)
        local ownedCount = 0
        local totalCount = 0
        local killedAny = false
        local viewEntries = S.farm.viewNetOwner and {} or nil

        for _, m in ipairs(ent:GetChildren()) do
            if isMobEntity(m) and isEntityAlive(m) then
                local mPos = getModelPosition(m)
                if mPos then
                    local dist = (mPos - myHrp.Position).Magnitude
                    if dist <= range then
                        totalCount = totalCount + 1
                        local owned = ik.isOwned(m)
                        if owned then
                            ownedCount = ownedCount + 1
                            if S.farm.instaKill and ik.tryKill(m) then
                                killedAny = true
                            end
                        end
                        if viewEntries then
                            table.insert(viewEntries, { mob = m, dist = dist, owned = owned })
                        end
                    end
                end
            end
        end

        if viewEntries then
            syncHighlights(viewEntries)
        elseif next(ik.highlights) ~= nil then
            ik.clearHighlights()
        end

        ik.ownedNearby = ownedCount
        ik.totalNearby = totalCount
        if not killedAny then
            if not S.farm.instaKill then
                ik.status = ownedCount > 0 and "Viewing (Owned!)" or "Viewing"
            elseif ownedCount > 0 then
                ik.status = string.format("Ready (<=%d%%)", math.floor(tonumber(S.farm.instaKillThreshold) or 80))
            elseif totalCount > 0 then
                ik.status = "Server-Owned (0 owned)"
            else
                ik.status = "Scanning..."
            end
        end
        task.wait(0.12)
    end)
end

-- Shared combat execution used by Auto Farm, Auto Boss, and Auto Main Story
local function executeCombatRotation(char, forceSkills)
    if not char then return end
    if S.farm.fastM1 and S._fastM1 then
        S._fastM1.markCombat(0.45)
    end
    local st = char:GetAttribute("ServerState")
    local canAct = (os.clock() >= (S.parry.parryingUntil or 0))
        and (st == nil or st == "Idle" or st == "Dashing" or st == "Sprinting")
    if not canAct then return end

    if S.farm.autoEquipWeapon then
        S._ensureWeaponEquipped(char)
    end

    local equipped = char:GetAttribute("Equipped") == true
    if S.farm.autoM1 then
        if S.farm.fastM1 and S._fastM1 then
            S._fastM1.firePulse(char, 0.035)
        elseif equipped then
            fireCharRemote("Toolbar", "Attack", true, false, false)
            task.wait(0.05)
            fireCharRemote("Toolbar", "M1", false)
        else
            fireCharRemote("Attack", true, false, false, nil, false, nil, nil)
            task.wait(0.05)
            fireCharRemote("Attack", false)
        end
    end

    if S.farm.autoCritical then
        fireCharRemote("Critical", true)
        task.wait(0.05)
        fireCharRemote("Critical", false)
    end

    if S.farm.autoExecute or (S._faction.isMarine() and S.faction.autoArrestDownedPirates) then
        local ent = Workspace:FindFirstChild("Entities")
        local myHrp = getHRP(char)
        if ent and myHrp then
            for _, m in ipairs(ent:GetChildren()) do
                local st = m:GetAttribute("ServerState")
                if st == "Unconscious" or st == "KnockedDown" then
                    local mp = getModelPosition(m)
                    if mp and (mp - myHrp.Position).Magnitude <= 14 then
                        if isMobEntity(m) and S.farm.autoExecute and S._faction.isSafeToExecute(m) then
                            fireCharRemote("Execute")
                            break
                        elseif S._faction.canArrestDownedPirate(m) then
                            if LocalPlayer:GetAttribute("MarineTakedownJail") ~= true then
                                S._faction.syncTakedownSetting(true)
                            end
                            fireCharRemote("Execute")
                            break
                        end
                    end
                end
            end
        end
    end

    if (S.farm.autoSkills or forceSkills) and (os.clock() - lastSkillCastAt >= (S.farm.skillInterval or 1.4)) then
        lastSkillCastAt = os.clock()
        useToolbarSkills()
    end
end

spawnLoop("AutoFarm", function()
    local farmingActive = (S.farm.enabled or S.farm.autoBoss) and not S.story.enabled and not S.mission.enabled and not S.outpost.enabled and not S.ship.enabled and not S.islandBoss.enabled
    if not farmingActive then
        if currentFarmTarget then
            currentFarmTarget = nil
            if not S.story.enabled and not S.mission.enabled and not S.outpost.enabled and not S.ship.enabled and not S.islandBoss.enabled then cancelMove() end
        end
        task.wait(0.2)
        return
    end

    local char = getChar()
    local hrp = getHRP(char)
    local hum = getHum(char)
    if not hrp or not hum or hum.Health <= 0 then
        currentFarmTarget = nil
        S.farm.healingNow = false
        task.wait(0.3)
        return
    end

    -- Heal In Sky (hold safely 140 studs above current position until HP recovers >= 85%)
    if S.farm.healInSky and hum.MaxHealth > 0 then
        local hpPct = (hum.Health / hum.MaxHealth) * 100
        if hpPct <= (S.farm.healThreshold or 35) then
            S.farm.healingNow = true
        elseif S.farm.healingNow and hpPct >= 85 then
            S.farm.healingNow = false
        end
        if S.farm.healingNow then
            cancelMove()
            local skyPos = Vector3.new(hrp.Position.X, math.max(hrp.Position.Y, 260), hrp.Position.Z)
            if (hrp.Position.Y < 240) then
                skyPos = hrp.Position + Vector3.new(0, 145, 0)
            end
            hrp.AssemblyLinearVelocity = Vector3.zero
            hrp.CFrame = CFrame.new(skyPos)
            task.wait(0.25)
            return
        end
    else
        S.farm.healingNow = false
    end

    local keepCurrent = currentFarmTarget and (
        isEntityAlive(currentFarmTarget)
        or (S.farm.autoExecute and isEntityDowned(currentFarmTarget))
    )
    if not keepCurrent then
        currentFarmTarget = findFarmTarget()
    elseif isEntityAlive(currentFarmTarget) then
        local better = findFarmTarget()
        if better and better ~= currentFarmTarget then
            currentFarmTarget = better
        end
    end

    if not currentFarmTarget then
        local qPos = (not S.farm.autoBoss and S.farm.mode == "Quest Target") and getQuestTargetPosition() or nil
        if qPos and (hrp.Position - qPos).Magnitude > 20 then
            moveToCFrame(CFrame.new(qPos + Vector3.new(0, 6, 0)))
        elseif moveState.active then
            cancelMove()
        end
        if S.farm.autoBoss and S.farm.bossServerHop and not bossHopRequested then
            bossMissingSince = bossMissingSince or os.clock()
            if os.clock() - bossMissingSince >= 6.0 then
                bossHopRequested = true
                if S.library then S.library:Notify("Boss not found — hopping servers...", 3) end
                hopToPublicServer()
            end
        else
            bossMissingSince = nil
        end
        task.wait(0.25)
        return
    end
    bossMissingSince = nil
    bossHopRequested = false

    -- If current target was knocked Unconscious (20s max wakeup in Nov 27 patch), close in and Execute immediately
    if S.farm.autoExecute and currentFarmTarget:GetAttribute("ServerState") == "Unconscious" then
        cancelMove()
        local tPos = getModelPosition(currentFarmTarget)
        if tPos then
            moveToCFrame(CFrame.new(tPos + Vector3.new(0, 2.2, 2.0)), true)
            fireCharRemote("Execute")
        end
        task.wait(0.2)
        return
    end

    -- Continuous follower: Far (> tpThreshold) = Instant TP, Close (<= tpThreshold) = Smooth Tween
    if not moveState.active or not moveState.continuous then
        followTargetGetter(function()
            if not (S.farm.enabled or S.farm.autoBoss) or S.story.enabled or S.mission.enabled or S.outpost.enabled or S.ship.enabled or S.islandBoss.enabled or not currentFarmTarget then return nil end
            return computeFarmTargetCF(currentFarmTarget)
        end)
    end

    local tPos = getModelPosition(currentFarmTarget)
    if tPos and (hrp.Position - tPos).Magnitude <= ((S.farm.distance or 8) + 8) then
        if S.farm.instaKill and S._instaKill then
            S._instaKill.tryKill(currentFarmTarget)
        end
        executeCombatRotation(char, false)
    end

    task.wait(S.farm.fastM1 and 0.04 or 0.12)
end)

