-- ============================================================================
-- WORLD COLLECT (FRUITS, CHESTS, FINDS) & BOAT BOOST
-- ============================================================================
local function getManagedChests()
    local list, seen = {}, {}
    for _, c in ipairs(CollectionService:GetTagged("ManagedLootChest")) do
        if c and c.Parent and not seen[c] then
            seen[c] = true
            table.insert(list, c)
        end
    end
    local regions = Workspace:FindFirstChild("Map") and Workspace.Map:FindFirstChild("Regions")
    if regions then
        for _, r in ipairs(regions:GetChildren()) do
            local pp = r:FindFirstChild("ProximityPrompts")
            local lc = pp and pp:FindFirstChild("LootChests")
            if lc then
                for _, c in ipairs(lc:GetChildren()) do
                    if not seen[c] then
                        seen[c] = true
                        table.insert(list, c)
                    end
                end
            end
        end
    end
    return list
end

local function getActiveFinds()
    local finds = {}
    local fcMod = LocalPlayer.PlayerScripts:FindFirstChild("MainPlayer")
        and LocalPlayer.PlayerScripts.MainPlayer:FindFirstChild("FindsClient")
    if fcMod then
        local ok, FC = pcall(require, fcMod)
        if ok and type(FC) == "table" and type(FC.Start) == "function" then
            for _, uv in ipairs(debug.getupvalues(FC.Start)) do
                if type(uv) == "table" then
                    for id, entry in pairs(uv) do
                        if type(entry) == "table" and type(entry.Item) == "table" and typeof(entry.Item.Position) == "Vector3" then
                            table.insert(finds, { id = id, item = entry.Item, prompt = entry.Prompt })
                        end
                    end
                end
            end
        end
    end
    return finds
end

-- ============================================================================
-- WORLD COLLECT: UNIFIED ISLAND-HOP UNDERGROUND STEALTH CHEST & FRUIT FARM
-- ============================================================================
local underHoldCF = nil

local HOP_ISLANDS = {
    { name = "Goa Kingdom",        pos = Vector3.new(-1380, 19, -1561) },
    { name = "Goa Kingdom (Mid)",  pos = Vector3.new(-1750, 35, -750) },
    { name = "Goa Kingdom (Dock)", pos = Vector3.new(-2350, 17, 680) },
    { name = "Goa Forest",         pos = Vector3.new(-1394, 122, 884) },
    { name = "Shells Town",        pos = Vector3.new(-7746, 14, 738) },
    { name = "Arlong Park",        pos = Vector3.new(-5490, 3, -4449) },
    { name = "Loguetown",          pos = Vector3.new(5764, 28, 1008) },
    { name = "Alabasta",           pos = Vector3.new(-4978, 30, 5728) },
    { name = "Alabasta (North)",   pos = Vector3.new(-5013, 30, 6326) },
    { name = "Marine Outpost",     pos = Vector3.new(-2634, 20, 4130) },
    { name = "Marrow Island",      pos = Vector3.new(-10173, 16, 5818) },
    { name = "Armament Island",    pos = Vector3.new(-5250, 14, 10645) },
    { name = "Observation Island", pos = Vector3.new(1773, 41, 6424) },
    { name = "Skypiea",            pos = Vector3.new(-5363, 4690, -3735) },
    { name = "Thriller Bark",      pos = Vector3.new(3574, 17, -4215) },
}

local function setUnderHold(cf)
    underHoldCF = cf
    if cf then
        cancelMove()
        local hrp = getHRP()
        if hrp then
            setCharNoclip()
            hrp.AssemblyLinearVelocity = Vector3.zero
            hrp.AssemblyAngularVelocity = Vector3.zero
            hrp.CFrame = cf
        end
    else
        restoreCollisions()
    end
end

local function releaseUnderHoldSafely(returnCF)
    local prev = underHoldCF
    underHoldCF = nil
    cleanupFarmGyro(false)
    local hrp = getHRP()
    if hrp then
        hrp.AssemblyLinearVelocity = Vector3.zero
        hrp.AssemblyAngularVelocity = Vector3.zero
        if returnCF then
            hrp.CFrame = returnCF
        elseif prev then
            hrp.CFrame = CFrame.new(prev.Position + Vector3.new(0, 8, 0))
        end
    end
    restoreCollisions()
end

S._under = {
    set = setUnderHold,
    release = releaseUnderHoldSafely,
    isActive = function() return underHoldCF ~= nil end,
}

local function getChestLootItems(chest)
    local items = {}
    if not chest or not chest.Parent then return items end
    for _, ch in ipairs(chest:GetChildren()) do
        if ch:IsA("Folder") then
            table.insert(items, ch)
        end
    end
    return items
end

local function getChestAnchorPos(chest, pp)
    local root = chest and chest:FindFirstChild("RootPart")
    if root and root:IsA("BasePart") then return root.Position end
    if pp and pp.Parent then
        if pp.Parent:IsA("Attachment") then return pp.Parent.WorldPosition end
        if pp.Parent:IsA("BasePart") then return pp.Parent.Position end
    end
    return getModelPosition(chest)
end

-- Auto Insta-Loot Opened Chests (fires LootAll + per-item fallback & hides modal)
local lootChestRemote = Remotes:FindFirstChild("LootChest")
local lootChestUIMod
pcall(function()
    lootChestUIMod = require(LocalPlayer.PlayerGui:WaitForChild("MainGui"):WaitForChild("LootChest"))
end)

local openedChestStamps = setmetatable({}, { __mode = "k" })

if lootChestRemote and lootChestRemote:IsA("RemoteEvent") then
    addConn(lootChestRemote.OnClientEvent:Connect(function(chestObj)
        if not S.live or S.unloading then return end
        if chestObj then
            openedChestStamps[chestObj] = os.clock()
        end
        if (S.world.instaLootOpened or S.world.autoHopLoot) and chestObj then
            task.spawn(function()
                for attempt = 1, 5 do
                    if not S.live or S.unloading or not chestObj.Parent then break end
                    local items = getChestLootItems(chestObj)
                    if #items == 0 then break end
                    pcall(function()
                        lootChestRemote:FireServer(chestObj, "LootAll")
                    end)
                    for _, itemFolder in ipairs(items) do
                        if itemFolder.Parent == chestObj then
                            pcall(function()
                                lootChestRemote:FireServer(chestObj, itemFolder)
                            end)
                        end
                    end
                    task.wait(0.18)
                end
                if lootChestUIMod and type(lootChestUIMod.HideLootChest) == "function" then
                    pcall(lootChestUIMod.HideLootChest)
                end
            end)
        end
    end))
end

local function stealthUnderLootChest(chest, shouldContinueFn)
    local hrp = getHRP()
    if not hrp or not chest or not chest.Parent then return false end
    local pp = chest:FindFirstChildWhichIsA("ProximityPrompt", true)
    local pos = getChestAnchorPos(chest, pp)
    if not pos then return false end

    local initialItems = getChestLootItems(chest)
    if #initialItems == 0 and (not pp or not pp.Enabled) then
        return false
    end

    -- Anchor safely underground right below RootPart (within MaxActivationDistance = 5)
    local depth = math.clamp(S.world.underDepth or 3.2, 2.0, 4.2)
    setUnderHold(CFrame.new(pos - Vector3.new(0, depth, 0)))

    -- Wait for server to replicate our new CFrame position before triggering prompt
    task.wait(0.28)

    local deadline = os.clock() + 3.5
    local lootedConfirmed = false
    local promptFired = false

    while os.clock() < deadline do
        if not S.live or S.unloading or (shouldContinueFn and not shouldContinueFn()) then
            break
        end
        if not chest.Parent then
            lootedConfirmed = true
            break
        end

        -- Refresh anchor in case chest parts just streamed in
        local curPos = getChestAnchorPos(chest, pp)
        if curPos then
            setUnderHold(CFrame.new(curPos - Vector3.new(0, depth, 0)))
        end

        -- 1. ALWAYS trigger prompt first until OnClientEvent confirms open (or prompt disables)
        if not openedChestStamps[chest] and pp and pp.Parent and pp.Enabled then
            promptFired = true
            if type(fireproximityprompt) == "function" then
                pcall(fireproximityprompt, pp)
            else
                pcall(function() pp:InputHoldBegin() task.wait(0.05) pp:InputHoldEnd() end)
            end
            task.wait(0.22)
        end

        local remaining = getChestLootItems(chest)
        local isOpened = openedChestStamps[chest] ~= nil
        local promptClosed = (not pp) or (not pp.Parent) or (not pp.Enabled)

        -- Only declare empty AFTER chest actually opened (with short grace) or prompt closed
        if #remaining == 0 and (isOpened or promptClosed or (promptFired and #initialItems > 0)) then
            if isOpened and (os.clock() - openedChestStamps[chest]) < 0.16 then
                task.wait(0.16)
                remaining = getChestLootItems(chest)
            end
            if #remaining == 0 then
                lootedConfirmed = true
                break
            end
        end

        -- 2. Fire LootAll AND individual folder pickups (handles TakeAllDelay / partial loot)
        if lootChestRemote and chest.Parent then
            pcall(function()
                lootChestRemote:FireServer(chest, "LootAll")
            end)
            for _, itemFolder in ipairs(remaining) do
                if itemFolder.Parent == chest then
                    pcall(function()
                        lootChestRemote:FireServer(chest, itemFolder)
                    end)
                end
            end
        end

        if lootChestUIMod and type(lootChestUIMod.HideLootChest) == "function" then
            pcall(lootChestUIMod.HideLootChest)
        end

        task.wait(0.24)
    end

    if lootChestUIMod and type(lootChestUIMod.HideLootChest) == "function" then
        pcall(lootChestUIMod.HideLootChest)
    end

    if lootedConfirmed or #getChestLootItems(chest) < #initialItems then
        S.world.chestsLooted = S.world.chestsLooted + 1
        return true
    end
    return false
end

local function stealthUnderCollectFruit(fruit, shouldContinueFn)
    local hrp = getHRP()
    if not hrp or not fruit or not fruit.Parent then return false end
    local pp = fruit:FindFirstChild("FruitPickPrompt", true) or fruit:FindFirstChildWhichIsA("ProximityPrompt", true)
    local pos = getChestAnchorPos(fruit, pp)
    if not pos or not pp or not pp.Enabled then return false end

    local depth = math.clamp(S.world.underDepth or 3.2, 2.0, 4.2)
    setUnderHold(CFrame.new(pos - Vector3.new(0, depth, 0)))
    task.wait(0.24)

    local deadline = os.clock() + 2.5
    local picked = false
    while os.clock() < deadline do
        if not S.live or S.unloading or (shouldContinueFn and not shouldContinueFn()) then
            break
        end
        if not fruit.Parent or not pp.Parent or not pp.Enabled then
            picked = true
            break
        end
        if type(fireproximityprompt) == "function" then
            pcall(fireproximityprompt, pp)
        end
        task.wait(0.22)
    end

    if picked or not fruit.Parent then
        S.world.fruitsCollected = S.world.fruitsCollected + 1
        return true
    end
    return false
end

local CHEST_RARITY_RANK = {
    Common = 1,
    Uncommon = 2,
    Rare = 3,
    Epic = 4,
    Mythic = 5,
    Legendary = 6,
}

local CHEST_RARITY_COLORS = {
    Common = Color3.fromRGB(205, 205, 215),
    Uncommon = Color3.fromRGB(115, 225, 130),
    Rare = Color3.fromRGB(85, 175, 255),
    Epic = Color3.fromRGB(190, 110, 255),
    Mythic = Color3.fromRGB(255, 85, 115),
    Legendary = Color3.fromRGB(255, 195, 65),
}

local function chestPassesRarityFilter(chest)
    local minSel = S.world.chestMinRarity or "All"
    if minSel == "All" then return true end
    local minRank = 1
    if minSel == "Rare+" then minRank = 3
    elseif minSel == "Epic+" then minRank = 4
    elseif minSel == "Mythic+" or minSel == "Legendary+" then minRank = 5
    elseif minSel == "Legendary Only" or minSel == "Mythic Only" then minRank = 6 end
    local r = tostring(chest:GetAttribute("ChestRarity") or "Common")
    return (CHEST_RARITY_RANK[r] or 1) >= minRank
end

local function scanAndLootCurrentIsland(shouldContinueFn)
    local lootedChests, lootedFruits = 0, 0
    local visited = {}
    for pass = 1, 4 do
        if shouldContinueFn and not shouldContinueFn() then break end
        local foundThisPass = false

        -- 1. Fruits first (highest value!)
        if S.world.includeFruits then
            local wf = Workspace:FindFirstChild("WorldFruits")
            if wf then
                for _, fruit in ipairs(wf:GetChildren()) do
                    if shouldContinueFn and not shouldContinueFn() then break end
                    if not visited[fruit] then
                        visited[fruit] = true
                        S.world.hopStatus = "Under-Looting Fruit: " .. fruit.Name
                        if stealthUnderCollectFruit(fruit, shouldContinueFn) then
                            lootedFruits = lootedFruits + 1
                            foundThisPass = true
                        end
                    end
                end
            end
        end

        -- 2. ManagedLootChests (stealth underground, verified empty before moving!)
        if S.world.includeChests then
            for _, chest in ipairs(getManagedChests()) do
                if shouldContinueFn and not shouldContinueFn() then break end
                if not visited[chest] and chestPassesRarityFilter(chest) then
                    local pp = chest:FindFirstChildWhichIsA("ProximityPrompt", true)
                    local items = getChestLootItems(chest)
                    if (pp and pp.Enabled) or #items > 0 then
                        visited[chest] = true
                        local rarity = tostring(chest:GetAttribute("ChestRarity") or "Chest")
                        S.world.hopStatus = "Under-Looting [" .. rarity .. "] (" .. #items .. " items)"
                        if stealthUnderLootChest(chest, shouldContinueFn) then
                            lootedChests = lootedChests + 1
                            foundThisPass = true
                        end
                    end
                end
            end
        end

        -- 3. Optional Finds
        if S.world.includeFinds then
            local findEvent = Remotes:FindFirstChild("FindEvent")
            for _, f in ipairs(getActiveFinds()) do
                if shouldContinueFn and not shouldContinueFn() then break end
                if not visited[f.id] then
                    visited[f.id] = true
                    local depth = math.clamp(S.world.underDepth or 3.8, 2.2, 4.7)
                    setUnderHold(CFrame.new(f.item.Position - Vector3.new(0, depth, 0)))
                    task.wait(0.08)
                    if f.prompt and f.prompt.Parent and type(fireproximityprompt) == "function" then
                        pcall(fireproximityprompt, f.prompt)
                    elseif findEvent then
                        pcall(function() findEvent:FireServer("Claim", f.id) end)
                    end
                    foundThisPass = true
                    task.wait(0.15)
                end
            end
        end

        if not foundThisPass then break end
        task.wait(0.25)
    end
    return lootedChests, lootedFruits
end

function API.RunFullIslandSweep()
    local hrp = getHRP()
    if not hrp then return 0, 0 end
    local origCF = hrp.CFrame
    local totalC, totalF = 0, 0
    local aliveFn = function() return S.live and not S.unloading end

    for _, isl in ipairs(HOP_ISLANDS) do
        if not aliveFn() then break end
        S.world.hopStatus = "Hopping -> " .. isl.name
        local anchor = getRegionPosition(isl.name) or isl.pos
        setUnderHold(CFrame.new(anchor - Vector3.new(0, 6, 0)))
        task.wait(math.clamp(S.world.islandStreamWait or 1.6, 0.5, 5))
        local c, f = scanAndLootCurrentIsland(aliveFn)
        totalC = totalC + c
        totalF = totalF + f
    end

    releaseUnderHoldSafely(origCF)
    S.world.hopStatus = string.format("Sweep done (%d chests, %d fruits)", totalC, totalF)
    return totalC, totalF
end

local hopIslandIndex = 1
local hopSavedReturnCF = nil
local hopEmptyStreak = 0
local hopLootServerRequested = false

spawnLoop("WorldCollect", function()
    local hrp = getHRP()
    if S.world.autoHopLoot and not S.outpost.enabled and not S.ship.enabled and not S.islandBoss.enabled and hrp then
        if not hopSavedReturnCF then
            hopSavedReturnCF = hrp.CFrame
            hopEmptyStreak = 0
            hopLootServerRequested = false
        end
        local keepGoing = function() return S.live and not S.unloading and S.world.autoHopLoot and not S.outpost.enabled and not S.ship.enabled and not S.islandBoss.enabled end

        -- Loot everything currently streamed in first
        local cNow, fNow = scanAndLootCurrentIsland(keepGoing)
        if cNow > 0 or fNow > 0 then
            hopEmptyStreak = 0
        end
        if not keepGoing() then
            if not S.outpost.enabled and not S.ship.enabled and not S.islandBoss.enabled then
                releaseUnderHoldSafely(hopSavedReturnCF)
            end
            hopSavedReturnCF = nil
            hopEmptyStreak = 0
            S.world.hopStatus = "Idle"
            return
        end

        -- Nothing left here -> hop underground to the next island!
        if cNow == 0 and fNow == 0 then
            local isl = HOP_ISLANDS[hopIslandIndex]
            hopIslandIndex = (hopIslandIndex % #HOP_ISLANDS) + 1
            if isl then
                S.world.hopStatus = "Scanning " .. isl.name .. "..."
                local anchor = getRegionPosition(isl.name) or isl.pos
                setUnderHold(CFrame.new(anchor - Vector3.new(0, 6, 0)))
                local waitLeft = math.clamp(S.world.islandStreamWait or 1.6, 0.5, 5)
                while waitLeft > 0 and keepGoing() do
                    task.wait(0.2)
                    waitLeft = waitLeft - 0.2
                end
                if keepGoing() then
                    local cNext, fNext = scanAndLootCurrentIsland(keepGoing)
                    if cNext > 0 or fNext > 0 then
                        hopEmptyStreak = 0
                    else
                        hopEmptyStreak = hopEmptyStreak + 1
                        if S.world.autoHopServerEmpty and hopEmptyStreak >= #HOP_ISLANDS and not hopLootServerRequested then
                            hopLootServerRequested = true
                            S.world.hopStatus = "Server empty — hopping..."
                            hopToPublicServer()
                        end
                    end
                end
            end
        end
    else
        if hopSavedReturnCF or (underHoldCF and not S.outpost.enabled and not S.ship.enabled and not S.islandBoss.enabled and not S.story.enabled and not S.world.dealerScanning) then
            if not S.outpost.enabled and not S.ship.enabled and not S.islandBoss.enabled and not S.story.enabled and not S.world.dealerScanning then
                releaseUnderHoldSafely(hopSavedReturnCF)
            end
            hopSavedReturnCF = nil
            hopEmptyStreak = 0
            S.world.hopStatus = "Idle"
        end
    end

    if S.world.boatBoost then
        local be = Remotes:FindFirstChild("BoatEvent")
        if be then
            pcall(function() be:FireServer("Boost", true) end)
        end
    end

    task.wait(0.3)
end)

-- ============================================================================
-- AUTO CAPTURE OUTPOST (UNDERGROUND 9m STEALTH HANG + SPOILS AUTO-LOOT)
-- ============================================================================
local outpostSavedReturnCF = nil
local lastOutpostCapturedName = nil
local lastOutpostCapturedAt = 0

local territoryRemote = Remotes:FindFirstChild("TerritoryEvent")
if territoryRemote and territoryRemote:IsA("RemoteEvent") then
    addConn(territoryRemote.OnClientEvent:Connect(function(action, payload)
        if not S.live or S.unloading or type(payload) ~= "table" then return end
        local myFaction = LocalPlayer:GetAttribute("Faction")
        if action == "Captured" and payload.Faction == myFaction then
            lastOutpostCapturedName = tostring(payload.Territory or "")
            lastOutpostCapturedAt = os.clock()
        elseif action == "PurseWon" then
            local b = tonumber(payload.Beli) or 0
            local r = payload.Rarity and tostring(payload.Rarity) or ""
            S.outpost.lastPurse = string.format("+%dB %s", math.floor(b), r)
            lastOutpostCapturedAt = os.clock()
        end
    end))
end

local function getTerritoryEntries()
    local list = {}
    local terrFolder = ReplicatedStorage:FindFirstChild("Territories")
    if not terrFolder then return list end
    for _, folder in ipairs(terrFolder:GetChildren()) do
        local pos = parseVector3(folder:GetAttribute("Position"))
        if pos then
            table.insert(list, {
                name = folder.Name,
                folder = folder,
                pos = pos,
                owner = folder:GetAttribute("OwnerFaction"),
                hoistFaction = folder:GetAttribute("HoistFaction"),
                hoist = tonumber(folder:GetAttribute("Hoist")) or 0,
                contested = folder:GetAttribute("Contested") == true,
                purseBeli = tonumber(folder:GetAttribute("PurseBeli")) or 0,
                garrison = tonumber(folder:GetAttribute("Garrison")) or 0,
                disabled = folder:GetAttribute("TerritoryDisabled") == true,
            })
        end
    end
    table.sort(list, function(a, b) return a.name < b.name end)
    return list
end

local function getOutpostDropdownList()
    local list = { "Auto (Best Purse)" }
    local seen = {}
    for _, e in ipairs(getTerritoryEntries()) do
        if not seen[e.name] then
            seen[e.name] = true
            table.insert(list, e.name)
        end
    end
    if #list == 1 then
        for _, nm in ipairs({ "Goa Kingdom", "Shells Town", "Arlong Park", "Loguetown", "Alabasta", "Skypiea" }) do
            table.insert(list, nm)
        end
    end
    return list
end

local function getLiveFlagPosAndSabotage(regionName, fallbackPos)
    local regions = Workspace:FindFirstChild("Map") and Workspace.Map:FindFirstChild("Regions")
    local reg = regions and regions:FindFirstChild(regionName)
    local tf = reg and reg:FindFirstChild("TerritoryFlag")
    if tf then
        local sabPP = tf:FindFirstChild("TerritorySabotage", true)
        if sabPP and not sabPP:IsA("ProximityPrompt") then sabPP = nil end
        local pole = tf:FindFirstChild("Pole", true)
        local p = (pole and pole:IsA("BasePart") and pole.Position) or getModelPosition(tf) or fallbackPos
        return p, sabPP
    end
    return fallbackPos, nil
end

local function findNearestOutpostGuard(flagPos, myFaction)
    local ent = Workspace:FindFirstChild("Entities")
    if not ent or not flagPos then return nil end
    local best, bestD = nil, 70
    for _, m in ipairs(ent:GetChildren()) do
        if isMobEntity(m) and isEntityAlive(m) then
            local mFac = m:GetAttribute("Faction")
            if myFaction and mFac == myFaction then
                continue
            end
            local pos = getModelPosition(m)
            if pos then
                local d = (pos - flagPos).Magnitude
                if d < bestD then
                    local mt = tostring(m:GetAttribute("MobType") or ""):lower()
                    if mt ~= "civilian" and mt ~= "wildhare" and mt ~= "wilddeer" and mt ~= "shorecrab" then
                        bestD = d
                        best = m
                    end
                end
            end
        end
    end
    return best
end

local function lootOutpostSpoilsAround(flagPos, keepGoingFn)
    local looted = 0
    local visited = {}
    for pass = 1, 3 do
        if keepGoingFn and not keepGoingFn() then break end
        local foundAny = false
        for _, chest in ipairs(getManagedChests()) do
            if keepGoingFn and not keepGoingFn() then break end
            if not visited[chest] then
                local cPos = getModelPosition(chest)
                if cPos and (cPos - flagPos).Magnitude <= 95 then
                    local pp = chest:FindFirstChildWhichIsA("ProximityPrompt", true)
                    local items = getChestLootItems(chest)
                    if (pp and pp.Enabled) or #items > 0 then
                        visited[chest] = true
                        S.outpost.status = "Looting Outpost Chest..."
                        if stealthUnderLootChest(chest, keepGoingFn) then
                            looted = looted + 1
                            foundAny = true
                        end
                    end
                end
            end
        end
        local wf = Workspace:FindFirstChild("WorldFruits")
        if wf then
            for _, fruit in ipairs(wf:GetChildren()) do
                if keepGoingFn and not keepGoingFn() then break end
                local fPos = getModelPosition(fruit)
                if fPos and (fPos - flagPos).Magnitude <= 95 then
                    stealthUnderCollectFruit(fruit, keepGoingFn)
                end
            end
        end
        if not foundAny and pass >= 2 then break end
        task.wait(0.65)
    end
    return looted
end

local function pickTargetOutpost(myFaction)
    local entries = getTerritoryEntries()
    if S.outpost.target and S.outpost.target ~= "Auto (Best Purse)" then
        for _, e in ipairs(entries) do
            if e.name == S.outpost.target and not e.disabled then
                if e.owner ~= myFaction or e.hoist < 0.99 or e.hoistFaction ~= myFaction then
                    return e
                end
                return nil
            end
        end
        return nil
    end

    local best, bestScore = nil, -math.huge
    for _, e in ipairs(entries) do
        if not e.disabled and (e.owner ~= myFaction or e.hoist < 0.99 or e.hoistFaction ~= myFaction) then
            local score = (e.purseBeli or 0) - (e.contested and 800 or 0) - ((e.garrison or 0) * 150)
            if score > bestScore then
                bestScore = score
                best = e
            end
        end
    end
    return best
end

spawnLoop("AutoOutpost", function()
    if not S.outpost.enabled then
        if outpostSavedReturnCF then
            releaseUnderHoldSafely(outpostSavedReturnCF)
            outpostSavedReturnCF = nil
        end
        if S.outpost.status ~= "Idle" then
            S.outpost.status = "Idle"
        end
        task.wait(0.35)
        return
    end

    local char = getChar()
    local hrp = getHRP(char)
    local hum = getHum(char)
    if not char or not hrp or not hum or hum.Health <= 0 then
        S.outpost.status = "Waiting for character..."
        task.wait(0.5)
        return
    end

    local myFaction = LocalPlayer:GetAttribute("Faction")
    if myFaction ~= "Pirate" and myFaction ~= "Marine" then
        S.outpost.status = "Need Pirate/Marine faction"
        task.wait(1.0)
        return
    end

    if not outpostSavedReturnCF then
        outpostSavedReturnCF = hrp.CFrame
    end

    local target = pickTargetOutpost(myFaction)
    if not target then
        S.outpost.status = "All target outposts held (" .. myFaction .. ")"
        if underHoldCF then
            releaseUnderHoldSafely(outpostSavedReturnCF)
        end
        task.wait(1.5)
        return
    end

    local keepGoing = function() return S.live and not S.unloading and S.outpost.enabled end
    local depth = math.clamp(S.outpost.hangDepth or 9, 4, 24)
    local folder = target.folder
    local flagPos = target.pos

    -- 1. TP directly underneath the outpost flag (9 studs underground = hidden, still inside ZoneHeight 30 & Sabotage 12)
    S.outpost.status = string.format("TP -> %s (%dB)", target.name, target.purseBeli)
    setUnderHold(CFrame.new(flagPos - Vector3.new(0, depth, 0)))
    task.wait(0.85)

    local lastSabAt = 0
    local captureStart = os.clock()
    local captured = false

    while keepGoing() and folder and folder.Parent do
        char = getChar()
        hrp = getHRP(char)
        hum = getHum(char)
        if not char or not hrp or not hum or hum.Health <= 0 then
            break
        end

        local curOwner = folder:GetAttribute("OwnerFaction")
        local curHoistFac = folder:GetAttribute("HoistFaction")
        local curHoist = tonumber(folder:GetAttribute("Hoist")) or 0
        local curContested = folder:GetAttribute("Contested") == true
        local curGarrison = tonumber(folder:GetAttribute("Garrison")) or 0
        local curPurse = tonumber(folder:GetAttribute("PurseBeli")) or 0

        if curOwner == myFaction and curHoistFac == myFaction and curHoist >= 0.99 then
            captured = true
            break
        end
        if lastOutpostCapturedName == target.name and (os.clock() - lastOutpostCapturedAt) <= 4 and curOwner == myFaction then
            captured = true
            break
        end

        local livePos, sabPP = getLiveFlagPosAndSabotage(target.name, flagPos)
        flagPos = livePos or flagPos

        -- Fire TerritorySabotage prompt from underground if enabled (9m <= 12m range)
        if sabPP and sabPP.Enabled and (os.clock() - lastSabAt >= 2.5) then
            lastSabAt = os.clock()
            if type(fireproximityprompt) == "function" then
                pcall(fireproximityprompt, sabPP)
            end
        end

        -- If contested by Garrison NPC guards, eliminate them from Below (9 studs) then snap back under the flag
        local guard = (curContested or curGarrison > 0) and findNearestOutpostGuard(flagPos, myFaction) or nil
        if guard and (curContested or (os.clock() - captureStart > 3.5 and curHoistFac ~= myFaction and curHoist >= 0.99)) then
            local gPos = getModelPosition(guard)
            if gPos then
                S.outpost.status = string.format("Clearing guard @ %s", target.name)
                setUnderHold(CFrame.lookAt(gPos - Vector3.new(0, depth, 0), gPos, -Vector3.zAxis))
                if (hrp.Position - gPos).Magnitude <= (depth + 9) then
                    executeCombatRotation(char, false)
                end
                task.wait(0.14)
                continue
            end
        end

        -- Stealth hang 9 studs right beneath the flag
        setUnderHold(CFrame.new(flagPos - Vector3.new(0, depth, 0)))
        local pct = math.floor(math.clamp(curHoist, 0, 1) * 100)
        local phaseTag = (curHoistFac == myFaction) and ("Raising " .. pct .. "%") or ("Lowering " .. pct .. "%")
        local rewardTag = (myFaction == "Marine") and (curPurse .. "B +750 Merit") or (curPurse .. "B")
        S.outpost.status = string.format("%s: %s (%s)", target.name, phaseTag, rewardTag)
        task.wait(0.25)
    end

    if captured and keepGoing() then
        S.outpost.captured = S.outpost.captured + 1
        S.outpost.status = string.format("Captured %s! Looting spoils...", target.name)
        setUnderHold(CFrame.new(flagPos - Vector3.new(0, depth, 0)))
        task.wait(1.25)
        local chests = lootOutpostSpoilsAround(flagPos, keepGoing)
        S.outpost.status = string.format("Done %s (%d chest) %s", target.name, chests, S.outpost.lastPurse)
        task.wait(0.6)
    end
end)

-- ============================================================================
-- AUTO SHIP FARM ENGINE (RECALL/SPAWN -> HUNT ORDER -> SAIL -> BOARD -> UNDER-FARM -> LOOT -> 10s LOOP)
-- ============================================================================
;(function()
local SHIP_HARBOUR_DOCK_POS = Vector3.new(6546, 17, 1092)
local SHIP_HARBOUR_SAFESPOT_POS = Vector3.new(6546, 48, 1092)   -- 32 studs above Dock Sailor & HuntOrderBoard (in range, unreachable by mobs/events)
local SHIP_HARBOUR_SKYWAIT_POS = Vector3.new(6546, 125, 1092)   -- High sky hold while waiting for cooldowns
local boatEventRemote = Remotes:FindFirstChild("BoatEvent")
local bountyEventRemote = Remotes:FindFirstChild("BountyEvent")

local ClientBoatMod, BoardingRulesMod, HuntOrdersMod
pcall(function()
    ClientBoatMod = require(LocalPlayer.PlayerGui:WaitForChild("MainGui"):WaitForChild("ClientBoat"))
end)
pcall(function()
    local sharedMods = ReplicatedStorage:WaitForChild("Modules"):WaitForChild("Shared")
    BoardingRulesMod = require(sharedMods:WaitForChild("BoardingRules"))
    HuntOrdersMod = require(sharedMods:WaitForChild("HuntOrders"))
end)

local shipLastSteer, shipLastThrottle = nil, nil

local function shipResetHelm()
    shipLastSteer = 0
    shipLastThrottle = 0
    if boatEventRemote then
        pcall(function()
            boatEventRemote:FireServer("Helm", 0, 0)
        end)
    end
end

local function shipSendHelm(steer, throttle)
    if not boatEventRemote then return end
    if steer ~= nil and steer ~= shipLastSteer then
        shipLastSteer = steer
        pcall(function()
            boatEventRemote:FireServer("Helm", steer, nil)
        end)
    end
    if throttle ~= nil and throttle ~= shipLastThrottle then
        shipLastThrottle = throttle
        pcall(function()
            boatEventRemote:FireServer("Helm", nil, throttle)
        end)
    end
end

if bountyEventRemote and bountyEventRemote:IsA("RemoteEvent") then
    addConn(bountyEventRemote.OnClientEvent:Connect(function(kind, arg1, arg2)
        if not S.live or S.unloading then return end
        if kind == "OrderBoard" and type(arg1) == "table" then
            S.ship.lastBoard = arg1
            S.ship.lastBoardAt = os.clock()
        elseif kind == "OrderState" then
            local list = (type(arg2) == "table") and arg2 or ((type(arg1) == "table" and arg1.EndsAt) and { arg1 } or arg1)
            local found = nil
            if type(list) == "table" then
                if type(list.EndsAt) == "number" then
                    found = list
                else
                    for _, entry in ipairs(list) do
                        if type(entry) == "table" and type(entry.EndsAt) == "number" then
                            found = entry
                            break
                        end
                    end
                end
            end
            S.ship.activeOrder = found
        end
    end))
end

local function getOwnedBoatsTable()
    if ClientBoatMod and type(ClientBoatMod.GetOwnedBoats) == "function" then
        local ok, res = pcall(ClientBoatMod.GetOwnedBoats)
        if ok and type(res) == "table" then
            return res
        end
    end
    return {}
end

local function getShipBoatDropdownValues()
    local vals = { "Auto (Best Owned)" }
    local entries = {}
    for boatId, info in pairs(getOwnedBoatsTable()) do
        if type(boatId) == "string" and type(info) == "table" then
            table.insert(entries, { id = boatId, price = tonumber(info.PaidPrice) or 0 })
        end
    end
    table.sort(entries, function(a, b)
        if a.price ~= b.price then return a.price > b.price end
        return a.id < b.id
    end)
    for _, e in ipairs(entries) do
        table.insert(vals, e.id)
    end
    return vals
end

local function resolveChosenShipBoatId()
    local owned = getOwnedBoatsTable()
    if S.ship.boatId and S.ship.boatId ~= "Auto (Best Owned)" and owned[S.ship.boatId] then
        return S.ship.boatId
    end
    local bestId, bestPrice = nil, -1
    for boatId, info in pairs(owned) do
        if type(boatId) == "string" and type(info) == "table" then
            local price = tonumber(info.PaidPrice) or 0
            if price > bestPrice then
                bestPrice = price
                bestId = boatId
            end
        end
    end
    if bestId then return bestId end
    local active = LocalPlayer:GetAttribute("ActiveBoatId")
    if type(active) == "string" and active ~= "" then return active end
    return nil
end

local function findOwnedSpawnedBoat()
    local activeId = LocalPlayer:GetAttribute("ActiveBoatId")
    for _, b in ipairs(CollectionService:GetTagged("Boat")) do
        if b:IsA("Model") and b.Parent and b:GetAttribute("NpcShip") ~= true then
            local owner = b:GetAttribute("OwnerUserId") or b:GetAttribute("OwnerId") or b:GetAttribute("Owner")
            local bid = b:GetAttribute("BoatId") or b.Name
            if owner == LocalPlayer.UserId or (type(activeId) == "string" and activeId ~= "" and bid == activeId) then
                return b
            end
        end
    end
    return nil
end

local completedEnemyBoatIds = {}

local function findEnemyShipBoat(preferredBoatId, myBoatId)
    local fallback, fallbackDist = nil, math.huge
    local hrp = getHRP()
    local refPos = hrp and hrp.Position or Vector3.zero
    local now = os.clock()
    for _, b in ipairs(CollectionService:GetTagged("Boat")) do
        if b:IsA("Model") and b.Parent and b:GetAttribute("NpcShip") == true then
            local bid = b:GetAttribute("BoatId") or b.Name
            local doneAt = completedEnemyBoatIds[bid]
            if doneAt and (now - doneAt) < 180 then
                continue
            end
            if type(preferredBoatId) == "string" and preferredBoatId ~= "" and bid == preferredBoatId then
                return b
            end
            if type(myBoatId) == "string" and myBoatId ~= "" and b:GetAttribute("LashedTo") == myBoatId and b:GetAttribute("Sinking") ~= true then
                return b
            end
            if b:GetAttribute("Sinking") ~= true and b:GetAttribute("BoardingState") ~= "Taken" then
                local shipType = tostring(b:GetAttribute("ShipType") or b:GetAttribute("EnemyType") or b:GetAttribute("EncounterFaction") or b.Name):lower()
                local skipFriendlyShip = S._faction.isMarine() and S.faction.skipFriendlyMarineMobs
                    and (shipType:find("marine", 1, true) ~= nil)
                if not skipFriendlyShip then
                    local bp = getModelPosition(b)
                    local d = bp and (bp - refPos).Magnitude or math.huge
                    if d < fallbackDist then
                        fallbackDist = d
                        fallback = b
                    end
                end
            end
        end
    end
    return fallback
end

local function safeGlideToHarbourDock(keepGoing)
    local char = getChar()
    local hrp = getHRP(char)
    if not hrp then return false end

    if char and char:GetAttribute("ServerState") == "Boat" and boatEventRemote then
        shipResetHelm()
        pcall(function() boatEventRemote:FireServer("BoatDismount") end)
        task.wait(0.35)
    end
    if underHoldCF then
        releaseUnderHoldSafely(nil)
    end
    cancelMove()

    local startPos = hrp.Position
    local target = SHIP_HARBOUR_DOCK_POS
    local dist = (target - startPos).Magnitude
    if dist > 18 then
        local dur = math.clamp(dist / 340, 0.35, 3.0)
        local t0 = os.clock()
        while true do
            if keepGoing and not keepGoing() then return false end
            hrp = getHRP()
            if not hrp then return false end
            local a = math.clamp((os.clock() - t0) / dur, 0, 1)
            hrp.AssemblyLinearVelocity = Vector3.zero
            hrp.AssemblyAngularVelocity = Vector3.zero
            hrp.CFrame = CFrame.new(startPos:Lerp(target, a))
            if a >= 1 then break end
            RunService.Heartbeat:Wait()
        end
    end

    -- Hold briefly so Loguetown Harbour pier streams in solid and snap onto planks
    local t1 = os.clock()
    local rp = RaycastParams.new()
    rp.FilterType = Enum.RaycastFilterType.Exclude
    rp.FilterDescendantsInstances = { getChar() }
    while os.clock() - t1 < 1.1 do
        if keepGoing and not keepGoing() then return false end
        hrp = getHRP()
        if not hrp then return false end
        hrp.AssemblyLinearVelocity = Vector3.zero
        hrp.AssemblyAngularVelocity = Vector3.zero
        local hit = Workspace:Raycast(target + Vector3.new(0, 12, 0), Vector3.new(0, -30, 0), rp)
        if hit and hit.Material ~= Enum.Material.Water and hit.Position.Y > 4 then
            hrp.CFrame = CFrame.new(hit.Position + Vector3.new(0, 3.2, 0))
            return true
        end
        hrp.CFrame = CFrame.new(target)
        RunService.Heartbeat:Wait()
    end
    return true
end

local function safeHoldAtHarbourSafespot(keepGoing, highSky)
    local char = getChar()
    local hrp = getHRP(char)
    if not hrp then return false end

    if char and char:GetAttribute("ServerState") == "Boat" and boatEventRemote then
        shipResetHelm()
        pcall(function() boatEventRemote:FireServer("BoatDismount") end)
        task.wait(0.35)
    end
    cancelMove()

    local target = highSky and SHIP_HARBOUR_SKYWAIT_POS or SHIP_HARBOUR_SAFESPOT_POS
    local startPos = hrp.Position
    local dist = (target - startPos).Magnitude
    if dist > 25 then
        local dur = math.clamp(dist / 360, 0.25, 2.8)
        local t0 = os.clock()
        while true do
            if keepGoing and not keepGoing() then return false end
            hrp = getHRP()
            if not hrp then return false end
            local a = math.clamp((os.clock() - t0) / dur, 0, 1)
            local p = startPos:Lerp(target, a)
            setUnderHold(CFrame.new(p.X, math.max(p.Y, 48), p.Z))
            if a >= 1 then break end
            RunService.Heartbeat:Wait()
        end
    end

    setUnderHold(CFrame.new(target))
    task.wait(0.35)
    return true
end

local function findNearestDockSailor(refPos)
    local best, bestD = nil, math.huge
    for _, shop in ipairs(CollectionService:GetTagged("BoatShop")) do
        if shop and shop.Parent then
            local p = getModelPosition(shop)
            if p then
                local d = (p - refPos).Magnitude
                if d < bestD then
                    bestD = d
                    best = shop
                end
            end
        end
    end
    return best
end

local function shipRecallAndSpawnAtDock(keepGoing)
    if not boatEventRemote then return nil end
    local hrp = getHRP()
    if not hrp then return nil end

    local dockNpc = findNearestDockSailor(SHIP_HARBOUR_DOCK_POS)
    if not dockNpc or (hrp.Position - SHIP_HARBOUR_SAFESPOT_POS).Magnitude > 45 then
        safeHoldAtHarbourSafespot(keepGoing, false)
        hrp = getHRP()
        if not hrp then return nil end
        dockNpc = findNearestDockSailor(SHIP_HARBOUR_DOCK_POS)
    end
    if not dockNpc then return findOwnedSpawnedBoat() end

    local boatId = resolveChosenShipBoatId()
    if not boatId then return findOwnedSpawnedBoat() end

    local existing = findOwnedSpawnedBoat()
    local existingBid = existing and (existing:GetAttribute("BoatId") or existing.Name) or nil
    local existingPos = existing and getModelPosition(existing) or nil
    local existingHull = existing and tonumber(existing:GetAttribute("Hull")) or 0
    local existingMaxHull = existing and tonumber(existing:GetAttribute("MaxHull")) or 1
    local existingHealthy = existingMaxHull > 0 and (existingHull / existingMaxHull) >= 0.75
    local existingInHarbour = existing and (existing:GetAttribute("InSafeHarbour") == true or (existingPos and (existingPos - SHIP_HARBOUR_DOCK_POS).Magnitude <= 260))

    -- Reuse ship right away if it is already the chosen ship, healthy, and parked inside this harbour
    if existing and existingBid == boatId and existingInHarbour and existingHealthy then
        return existing
    end

    if existing then
        S.ship.status = "Recalling ship..."
        pcall(function() boatEventRemote:FireServer("Recall", dockNpc) end)
        local t0 = os.clock()
        while os.clock() - t0 < 3.0 do
            if keepGoing and not keepGoing() then return nil end
            if not findOwnedSpawnedBoat() then break end
            task.wait(0.2)
        end
        task.wait(0.45)
    end

    -- Wait cleanly if BoatSpawnCooldownEnds (or BoatCooldown) is still active
    local function getSpawnCdEnd()
        return math.max(
            tonumber(LocalPlayer:GetAttribute("BoatSpawnCooldownEnds")) or 0,
            tonumber(LocalPlayer:GetAttribute("BoatCooldown")) or 0
        )
    end
    local cdEnd = getSpawnCdEnd()
    local nowSrv = Workspace:GetServerTimeNow()
    if cdEnd > nowSrv and (cdEnd - nowSrv) < 120 then
        setUnderHold(CFrame.new(SHIP_HARBOUR_SKYWAIT_POS))
        while Workspace:GetServerTimeNow() < cdEnd + 0.5 do
            if keepGoing and not keepGoing() then return nil end
            local rem = math.max(0, cdEnd - Workspace:GetServerTimeNow())
            S.ship.status = string.format("Sky Safe Wait — Ship CD: %.0fs", rem)
            cdEnd = getSpawnCdEnd()
            task.wait(0.3)
        end
        setUnderHold(CFrame.new(SHIP_HARBOUR_SAFESPOT_POS))
        task.wait(0.25)
    end

    for spawnTry = 1, 2 do
        if keepGoing and not keepGoing() then return nil end
        setUnderHold(CFrame.new(SHIP_HARBOUR_SAFESPOT_POS))
        S.ship.status = "Spawning " .. tostring(boatId) .. "..."
        pcall(function() boatEventRemote:FireServer("Spawn", boatId, dockNpc) end)
        local t1 = os.clock()
        while os.clock() - t1 < 5.5 do
            if keepGoing and not keepGoing() then return nil end
            local spawned = findOwnedSpawnedBoat()
            if spawned then
                -- Wait for server to register InSafeHarbour = true so StartOrder succeeds on 1st try
                local tHarb = os.clock()
                while os.clock() - tHarb < 4.5 do
                    if keepGoing and not keepGoing() then return spawned end
                    if not spawned.Parent then break end
                    if spawned:GetAttribute("InSafeHarbour") == true then
                        break
                    end
                    S.ship.status = "Waiting for harbour dock sync..."
                    task.wait(0.25)
                end
                return spawned
            end
            task.wait(0.25)
        end
        -- Check if cooldown just appeared
        local retryCd = getSpawnCdEnd()
        if retryCd > Workspace:GetServerTimeNow() then
            while Workspace:GetServerTimeNow() < retryCd + 0.5 do
                if keepGoing and not keepGoing() then return nil end
                S.ship.status = string.format("Ship Spawn CD: %.0fs", math.max(0, retryCd - Workspace:GetServerTimeNow()))
                task.wait(0.3)
            end
        end
    end
    return findOwnedSpawnedBoat()
end

local function pickShipHuntOrderId(board)
    if type(board) ~= "table" or type(board.Orders) ~= "table" or #board.Orders == 0 then
        return nil
    end
    local wantTier = nil
    if S.ship.orderTier == "Tier 1" then wantTier = 1
    elseif S.ship.orderTier == "Tier 2" then wantTier = 2
    elseif S.ship.orderTier == "Tier 3" then wantTier = 3
    elseif S.ship.orderTier == "Tier 4" then wantTier = 4
    end

    local ranked = {}
    for idx, id in ipairs(board.Orders) do
        local tier = idx
        local beli = idx * 1000
        if HuntOrdersMod and type(HuntOrdersMod.Get) == "function" then
            local ok, def = pcall(HuntOrdersMod.Get, id)
            if ok and type(def) == "table" then
                if type(def.Tier) == "number" then tier = def.Tier end
                if type(def.Beli) == "number" then beli = def.Beli end
            end
        end
        table.insert(ranked, { id = id, tier = tier, beli = beli })
    end
    table.sort(ranked, function(a, b)
        if a.beli ~= b.beli then return a.beli > b.beli end
        return a.tier > b.tier
    end)

    if wantTier then
        for _, r in ipairs(ranked) do
            if r.tier == wantTier then return r.id end
        end
    end
    return ranked[1] and ranked[1].id or board.Orders[1]
end

local function takeShipHuntOrderAtDock(keepGoing)
    if not bountyEventRemote then return nil end
    if S.ship.activeOrder and type(S.ship.activeOrder.EndsAt) == "number" and S.ship.activeOrder.EndsAt > Workspace:GetServerTimeNow() then
        return S.ship.activeOrder
    end

    local unlockedTier, lockReason = S._faction.getUnlockedShipOrderTier()
    if unlockedTier <= 0 then
        S.ship.status = "Locked: " .. tostring(lockReason)
        task.wait(2.5)
        return nil
    end

    S.ship.status = string.format("Requesting %s Hunt Board...", S._faction.getActiveMode())
    local reqAt = os.clock()
    pcall(function() bountyEventRemote:FireServer("OrderBoard") end)
    while os.clock() - reqAt < 2.2 do
        if keepGoing and not keepGoing() then return nil end
        if S.ship.lastBoardAt >= reqAt and S.ship.lastBoard then break end
        task.wait(0.15)
    end

    local board = S.ship.lastBoard
    if not board then return nil end

    local cdEnds = tonumber(board.CooldownEnds) or 0
    local nowSrv = Workspace:GetServerTimeNow()
    if cdEnds > nowSrv then
        setUnderHold(CFrame.new(SHIP_HARBOUR_SKYWAIT_POS))
        while Workspace:GetServerTimeNow() < cdEnds + 0.4 do
            if keepGoing and not keepGoing() then return nil end
            local rem = math.max(0, cdEnds - Workspace:GetServerTimeNow())
            S.ship.status = string.format("Sky Safe Wait — Order CD: %.0fs", rem)
            task.wait(0.35)
        end
        setUnderHold(CFrame.new(SHIP_HARBOUR_SAFESPOT_POS))
        task.wait(0.25)
    end

    local orderId = pickShipHuntOrderId(board)
    if not orderId then
        S.ship.status = "No open hunt orders"
        return nil
    end

    setUnderHold(CFrame.new(SHIP_HARBOUR_SAFESPOT_POS))
    S.ship.status = "Taking order: " .. tostring(orderId)
    for attempt = 1, 2 do
        if keepGoing and not keepGoing() then return nil end
        local myB = findOwnedSpawnedBoat()
        if myB and myB:GetAttribute("InSafeHarbour") ~= true then
            local tH = os.clock()
            while os.clock() - tH < 3.5 and myB.Parent and myB:GetAttribute("InSafeHarbour") ~= true do
                if keepGoing and not keepGoing() then return nil end
                task.wait(0.25)
            end
        end
        pcall(function() bountyEventRemote:FireServer("StartOrder", orderId) end)
        local t0 = os.clock()
        while os.clock() - t0 < 2.8 do
            if keepGoing and not keepGoing() then return nil end
            if S.ship.activeOrder and type(S.ship.activeOrder.EndsAt) == "number" then
                return S.ship.activeOrder
            end
            task.wait(0.15)
        end
        task.wait(0.6)
    end
    return S.ship.activeOrder
end

local function mountOwnBoatHelm(boat, keepGoing)
    if not boat or not boat.Parent then return false end
    local vs = boat:FindFirstChildWhichIsA("VehicleSeat", true)
    local capPrompt = vs and vs:FindFirstChild("BoatCaptain")
    if not vs or not capPrompt then return false end

    for attempt = 1, 5 do
        if keepGoing and not keepGoing() then return false end
        local char = getChar()
        local hrp = getHRP(char)
        if not char or not hrp then return false end
        if char:GetAttribute("ServerState") == "Boat" or vs.Occupant ~= nil then
            if boat:GetAttribute("Anchored") == true and boatEventRemote then
                pcall(function() boatEventRemote:FireServer("ToggleAnchor") end)
                task.wait(0.2)
            end
            return true
        end

        S.ship.status = "Boarding own ship..."
        if underHoldCF then releaseUnderHoldSafely(nil) end
        hrp.AssemblyLinearVelocity = Vector3.zero
        hrp.AssemblyAngularVelocity = Vector3.zero
        hrp.CFrame = vs.CFrame + Vector3.new(0, 3.5, 0)
        task.wait(0.32)
        if type(fireproximityprompt) == "function" then
            pcall(fireproximityprompt, capPrompt)
        else
            pcall(function() capPrompt:InputHoldBegin() task.wait(0.05) capPrompt:InputHoldEnd() end)
        end
        task.wait(0.55)
    end

    local char = getChar()
    if char and (char:GetAttribute("ServerState") == "Boat" or vs.Occupant ~= nil) then
        if boat:GetAttribute("Anchored") == true and boatEventRemote then
            pcall(function() boatEventRemote:FireServer("ToggleAnchor") end)
            task.wait(0.2)
        end
        return true
    end
    return false
end

local function findDeckEnemiesForBoat(enemyBoat, enemyBoatId)
    local list = {}
    local ents = Workspace:FindFirstChild("Entities")
    if not ents then return list end
    local ePos = enemyBoat and enemyBoat.Parent and getModelPosition(enemyBoat) or nil
    local char = getChar()

    for _, m in ipairs(ents:GetChildren()) do
        if m ~= char and m:IsA("Model") and not Players:GetPlayerFromCharacter(m) then
            local deckId = m:GetAttribute("DeckBoatId")
            local h = m:FindFirstChildOfClass("Humanoid")
            local r = m:FindFirstChild("HumanoidRootPart")
            if h and h.Health > 0 and r and m:GetAttribute("ServerState") ~= "Dead" then
                if deckId == enemyBoatId then
                    table.insert(list, m)
                elseif deckId == nil and ePos and (r.Position - ePos).Magnitude <= 90 and isMobEntity(m) then
                    table.insert(list, m)
                end
            end
        end
    end
    return list
end

local function findNearestDeckEnemy(enemyBoat, enemyBoatId)
    local hrp = getHRP()
    local refPos = hrp and hrp.Position or (enemyBoat and getModelPosition(enemyBoat)) or Vector3.zero
    local best, bestD = nil, math.huge
    for _, m in ipairs(findDeckEnemiesForBoat(enemyBoat, enemyBoatId)) do
        local r = m:FindFirstChild("HumanoidRootPart")
        if r then
            local d = (r.Position - refPos).Magnitude
            if d < bestD then
                bestD = d
                best = m
            end
        end
    end
    return best
end

local function resolveBoardingChoicePick(myBoat)
    local availStr = tostring(LocalPlayer:GetAttribute("BoardingChoices") or "Repair,Renown,Spoils")
    local avail = {}
    for tok in availStr:gmatch("[^,]+") do
        avail[tok:match("^%s*(.-)%s*$")] = true
    end
    local pref = S.ship.boardingChoice or "Renown"
    if pref == "Auto (Repair <70%)" then
        local hull = myBoat and myBoat.Parent and tonumber(myBoat:GetAttribute("Hull")) or 100
        local maxHull = myBoat and myBoat.Parent and tonumber(myBoat:GetAttribute("MaxHull")) or 100
        if maxHull > 0 and (hull / maxHull) < 0.70 and avail.Repair then
            return "Repair"
        end
        return avail.Renown and "Renown" or (avail.Spoils and "Spoils" or "Repair")
    end
    if avail[pref] then return pref end
    return avail.Renown and "Renown" or (avail.Spoils and "Spoils" or "Repair")
end

local function getAllShipCandidateChests(myBoat)
    local list, seen = {}, {}
    local function addC(c)
        if c and c.Parent and not seen[c] then
            seen[c] = true
            table.insert(list, c)
        end
    end
    for _, c in ipairs(getManagedChests()) do
        addC(c)
    end
    local wsPP = Workspace:FindFirstChild("ProximityPrompts")
    local wsLC = wsPP and wsPP:FindFirstChild("LootChests")
    if wsLC then
        for _, c in ipairs(wsLC:GetChildren()) do
            addC(c)
        end
    end
    if myBoat and myBoat.Parent then
        for _, d in ipairs(myBoat:GetDescendants()) do
            if d:IsA("Model") and (d:GetAttribute("ManagedLootChest") == true or d:GetAttribute("LootSource") ~= nil or d.Name:lower():find("chest", 1, true)) then
                if #getChestLootItems(d) > 0 then
                    addC(d)
                end
            end
        end
    end
    return list
end

local function shipStandOnOwnBoat(myBoat)
    local safeCF = nil
    if myBoat and myBoat.Parent then
        local vs = myBoat:FindFirstChildWhichIsA("VehicleSeat", true)
        if vs then
            safeCF = vs.CFrame + Vector3.new(0, 5, 0)
        else
            local bp = getModelPosition(myBoat)
            if bp then safeCF = CFrame.new(bp + Vector3.new(0, 18, 0)) end
        end
    end
    if underHoldCF then
        releaseUnderHoldSafely(safeCF)
    elseif safeCF then
        local hrp = getHRP()
        if hrp and (hrp.Position - safeCF.Position).Magnitude > 45 then
            hrp.AssemblyLinearVelocity = Vector3.zero
            hrp.AssemblyAngularVelocity = Vector3.zero
            hrp.CFrame = safeCF
        end
    end
end

local function shipLootRewards(enemyBoat, enemyBoatId, orderId, myBoat, cycleStartServerTime, keepGoing)
    local lootedHere = 0
    local huntOrderChestLooted = 0
    local lootedSet = {}
    local lastEnemyPos = (enemyBoat and enemyBoat.Parent and getModelPosition(enemyBoat)) or (getHRP() and getHRP().Position)
    local wantSrc = type(orderId) == "string" and ("HuntOrder:" .. orderId) or nil

    local function isEligibleShipChest(chest, includeSeaWide)
        if not chest or not chest.Parent or lootedSet[chest] then return false end
        if #getChestLootItems(chest) == 0 then return false end
        local heldFor = chest:GetAttribute("HeldForUserId")
        if type(heldFor) == "number" and heldFor ~= 0 and heldFor ~= LocalPlayer.UserId then
            return false
        end
        local src = tostring(chest:GetAttribute("LootSource") or "")
        local ground = tostring(chest:GetAttribute("ChestGround") or "")
        local spawnT = tonumber(chest:GetAttribute("ChestSpawnTime")) or 0
        local cPos = getChestAnchorPos(chest, chest:FindFirstChildWhichIsA("ProximityPrompt", true))
        local refPos = (enemyBoat and enemyBoat.Parent and getModelPosition(enemyBoat)) or lastEnemyPos
        local boatPos = (myBoat and myBoat.Parent and getModelPosition(myBoat)) or (getHRP() and getHRP().Position)
        local nearEnemy = cPos and refPos and (cPos - refPos).Magnitude <= (includeSeaWide and 950 or 220)
        local nearBoat = cPos and boatPos and (cPos - boatPos).Magnitude <= (includeSeaWide and 950 or 260)

        -- Exact match by enemyBoatId, HeldForUserId == us, or EnemyShip/HuntOrder source
        if type(enemyBoatId) == "string" and enemyBoatId ~= "" and chest.Name:find(enemyBoatId, 1, true) ~= nil then
            return true, false
        end
        if heldFor == LocalPlayer.UserId and spawnT >= (cycleStartServerTime - 15) then
            return true, (src:sub(1, 10) == "HuntOrder:")
        end
        if src:find("EnemyShip", 1, true) ~= nil and (nearEnemy or nearBoat) then
            return true, false
        end
        if includeSeaWide then
            if (wantSrc and src == wantSrc and spawnT >= (cycleStartServerTime - 15))
                or (src:sub(1, 10) == "HuntOrder:" and spawnT >= (cycleStartServerTime - 15) and (nearEnemy or nearBoat or not cPos)) then
                return true, true
            end
            if (nearEnemy or nearBoat) and spawnT >= (cycleStartServerTime - 10) and (ground == "Sea" or ground == "Boat") then
                return true, true
            end
        else
            if nearEnemy and (ground == "Boat" or ground == "Sea" or spawnT >= (cycleStartServerTime - 10)) then
                return true, false
            end
        end
        return false, false
    end

    local function sweepChestsOnce(includeSeaWide, statusLabel, returnToBoatAfter)
        local foundThisPass = 0
        for _, chest in ipairs(getAllShipCandidateChests(myBoat)) do
            if keepGoing and not keepGoing() then break end
            local ok, isOrderChest = isEligibleShipChest(chest, includeSeaWide)
            if ok then
                lootedSet[chest] = true
                local rar = tostring(chest:GetAttribute("ChestRarity") or "")
                S.ship.status = string.format("%s [%s #%d]...", statusLabel, rar ~= "" and rar or "Chest", lootedHere + 1)
                if stealthUnderLootChest(chest, keepGoing) then
                    lootedHere = lootedHere + 1
                    S.ship.chestsLooted = S.ship.chestsLooted + 1
                    foundThisPass = foundThisPass + 1
                    if isOrderChest then huntOrderChestLooted = huntOrderChestLooted + 1 end
                elseif chest.Parent and #getChestLootItems(chest) > 0 then
                    lootedSet[chest] = nil
                end
                if returnToBoatAfter then
                    shipStandOnOwnBoat(myBoat)
                end
            end
        end
        return foundThisPass
    end

    -- 1. Sweep ALL deck / boss / enemy-ship chests until none remain for 1.6s (max 6s)
    S.ship.status = "Looting deck chests..."
    local tDeckStart = os.clock()
    local lastDeckFindAt = tDeckStart
    while os.clock() - tDeckStart < 6.0 do
        if keepGoing and not keepGoing() then break end
        if enemyBoat and enemyBoat.Parent then
            local ep = getModelPosition(enemyBoat)
            if ep then lastEnemyPos = ep end
        end
        local got = sweepChestsOnce(false, "Looting deck chest", false)
        if got > 0 then
            lastDeckFindAt = os.clock()
        elseif lootedHere > 0 and (os.clock() - lastDeckFindAt) >= 1.6 then
            break
        elseif lootedHere == 0 and (os.clock() - tDeckStart) >= 3.2 then
            break
        end
        task.wait(0.25)
    end

    -- 2. Submit BoardingChoice (Renown / Spoils / Repair) so enemy ship begins sinking & order completes
    local choiceId = LocalPlayer:GetAttribute("BoardingChoice")
    if type(choiceId) == "string" and choiceId ~= "" and boatEventRemote then
        local pick = resolveBoardingChoicePick(myBoat)
        S.ship.status = "Boarding choice: " .. pick
        pcall(function() boatEventRemote:FireServer("BoardingChoice", choiceId, pick) end)
        task.wait(0.6)
    end

    -- 3. Stand safely ON OUR OWN SHIP and wait for enemy ship to finish sinking + Hunt Order mission to complete!
    shipStandOnOwnBoat(myBoat)
    if S.ship.lootSeaChest and keepGoing() then
        local tSinkStart = os.clock()
        local missionDoneAt = nil
        local lastRewardFindAt = tSinkStart
        while keepGoing() and (os.clock() - tSinkStart) < 42.0 do
            local shipStillExists = enemyBoat ~= nil and enemyBoat.Parent ~= nil
            local orderStillActive = type(orderId) == "string" and S.ship.activeOrder ~= nil and S.ship.activeOrder.Id == orderId

            if shipStillExists then
                local ep = getModelPosition(enemyBoat)
                if ep then lastEnemyPos = ep end
            end

            -- Continuously sweep for the Mythic/Epic HuntOrder reward chest while waiting on our ship!
            local got = sweepChestsOnce(true, "Looting Hunt Order chest", true)
            if got > 0 then
                lastRewardFindAt = os.clock()
            end

            if not shipStillExists and not orderStillActive then
                if not missionDoneAt then
                    missionDoneAt = os.clock()
                end
                local afterDone = os.clock() - missionDoneAt
                local quiet = os.clock() - lastRewardFindAt
                -- Once enemy ship sunk & mission cleared: wait at least 6.5s for Mythic/HuntOrder chest (or 2.5s quiet after looting it!)
                if huntOrderChestLooted > 0 and quiet >= 2.5 then
                    break
                elseif afterDone >= 8.0 and quiet >= 2.5 then
                    break
                end
                S.ship.status = string.format("Order done! Waiting reward chest (%.0fs | +%d)", math.max(0, 8.0 - afterDone), lootedHere)
            else
                local waitState = shipStillExists and "Waiting enemy ship sink" or "Waiting order clear"
                S.ship.status = string.format("On ship — %s (%.0fs | +%d)", waitState, os.clock() - tSinkStart, lootedHere)
            end

            -- Keep standing safely on our own ship while waiting
            shipStandOnOwnBoat(myBoat)
            task.wait(0.4)
        end
    end

    if type(enemyBoatId) == "string" and enemyBoatId ~= "" then
        completedEnemyBoatIds[enemyBoatId] = os.clock()
    end

    shipStandOnOwnBoat(myBoat)
    return lootedHere
end

spawnLoop("AutoShipFarm", function()
    if not S.ship.enabled then
        if S.ship.status ~= "Idle" then
            S.ship.status = "Idle"
            S.ship.phase = "Idle"
            shipResetHelm()
            if underHoldCF and not S.outpost.enabled and not S.world.autoHopLoot and not S.story.enabled then
                releaseUnderHoldSafely(nil)
            end
        end
        task.wait(0.3)
        return
    end

    local keepGoing = function() return S.live and not S.unloading and S.ship.enabled end
    local char = getChar()
    local hrp = getHRP(char)
    local hum = getHum(char)
    if not char or not hrp or not hum or hum.Health <= 0 then
        S.ship.status = "Waiting for respawn..."
        task.wait(0.6)
        return
    end

    local cycleStartServerTime = Workspace:GetServerTimeNow()

    -- Check if we already have an active enemy ship / active hunt order (e.g. mid-hunt toggle)
    local myBoat = findOwnedSpawnedBoat()
    local myBoatId = myBoat and (myBoat:GetAttribute("BoatId") or myBoat.Name) or nil
    local activeOrder = S.ship.activeOrder
    if activeOrder and (tonumber(activeOrder.EndsAt) or 0) <= Workspace:GetServerTimeNow() then
        activeOrder = nil
        S.ship.activeOrder = nil
    end

    local existingEnemy = findEnemyShipBoat(activeOrder and activeOrder.ShipBoatId, myBoatId)
    local alreadyLashed = existingEnemy and existingEnemy.Parent
        and (existingEnemy:GetAttribute("BoardingState") == "Lashed" or existingEnemy:GetAttribute("BoardingState") == "Taken")

    -- PHASE 1 & 2: Sky Safespot above Harbour -> Recall & Spawn Ship -> Take Highest-Reward Hunt Quest
    if not alreadyLashed and not activeOrder then
        S.ship.phase = "Dock"
        S.ship.status = "Gliding to Harbour Sky Safespot..."
        if not safeHoldAtHarbourSafespot(keepGoing, false) then return end

        S.ship.phase = "Spawn"
        myBoat = shipRecallAndSpawnAtDock(keepGoing)
        if not keepGoing() then return end
        if not myBoat then
            S.ship.status = "Ship spawn failed — retrying..."
            task.wait(2.0)
            return
        end
        myBoatId = myBoat:GetAttribute("BoatId") or myBoat.Name

        S.ship.phase = "Quest"
        activeOrder = takeShipHuntOrderAtDock(keepGoing)
        if not keepGoing() then return end
        if not activeOrder then
            task.wait(1.2)
            return
        end
    elseif not myBoat then
        S.ship.phase = "Spawn"
        myBoat = shipRecallAndSpawnAtDock(keepGoing)
        if not keepGoing() or not myBoat then
            task.wait(1.5)
            return
        end
        myBoatId = myBoat:GetAttribute("BoatId") or myBoat.Name
    end

    local orderId = activeOrder and activeOrder.Id or nil
    local enemyBoat = findEnemyShipBoat(activeOrder and activeOrder.ShipBoatId, myBoatId)

    -- PHASE 3, 4 & 5: Board Own Ship -> Sail to Sighting / Enemy Ship -> Board (Lash & Swing)
    if not (enemyBoat and enemyBoat.Parent and (enemyBoat:GetAttribute("BoardingState") == "Lashed" or enemyBoat:GetAttribute("BoardingState") == "Taken")) then
        S.ship.phase = "Mount"
        if not mountOwnBoatHelm(myBoat, keepGoing) then
            S.ship.status = "Could not take helm — retrying..."
            task.wait(1.2)
            return
        end

        S.ship.phase = "Sail"
        local sailDeadline = os.clock() + 210
        local lastBoostAt = 0
        local lastBoardTryAt = 0
        local lastProgressPos = (myBoat.PrimaryPart and myBoat.PrimaryPart.Position) or Vector3.zero
        local lastProgressAt = os.clock()
        local reverseUntil = 0
        local lashed = false

        while keepGoing() and os.clock() < sailDeadline do
            if not myBoat or not myBoat.Parent then break end
            char = getChar()
            hum = getHum(char)
            if not char or not hum or hum.Health <= 0 then break end

            -- Re-take helm if dismounted unexpectedly
            if char:GetAttribute("ServerState") ~= "Boat" then
                if not mountOwnBoatHelm(myBoat, keepGoing) then
                    task.wait(0.4)
                    continue
                end
            end
            if myBoat:GetAttribute("Anchored") == true and boatEventRemote then
                pcall(function() boatEventRemote:FireServer("ToggleAnchor") end)
            end

            activeOrder = S.ship.activeOrder
            enemyBoat = findEnemyShipBoat(activeOrder and activeOrder.ShipBoatId, myBoatId)
            local myBase = myBoat.PrimaryPart or myBoat:FindFirstChild("Base")
            if not myBase then break end
            local mp = myBase.Position

            -- Check if enemy ship already lashed or taken
            if enemyBoat and enemyBoat.Parent then
                local bState = enemyBoat:GetAttribute("BoardingState")
                if bState == "Lashed" or bState == "Taken" then
                    lashed = true
                    break
                end
                if bState == "Lashing" then
                    S.ship.phase = "Boarding"
                    S.ship.status = "Lashing onto enemy ship..."
                    shipResetHelm()
                    task.wait(0.2)
                    continue
                end
            end

            -- Pick destination: live enemy ship if spawned, else SightX/SightZ
            local targetPos = nil
            local enemyBase = enemyBoat and enemyBoat.Parent and (enemyBoat.PrimaryPart or enemyBoat:FindFirstChild("Base")) or nil
            if enemyBase then
                local ep = enemyBase.Position
                local distNow = Vector3.new(ep.X - mp.X, 0, ep.Z - mp.Z).Magnitude
                local eFwd = Vector3.new(enemyBase.CFrame.LookVector.X, 0, enemyBase.CFrame.LookVector.Z)
                eFwd = eFwd.Magnitude > 0.01 and eFwd.Unit or Vector3.zAxis
                targetPos = ep + eFwd * math.clamp(distNow * 0.22, 0, 75)
            elseif activeOrder and type(activeOrder.SightX) == "number" and type(activeOrder.SightZ) == "number" then
                targetPos = Vector3.new(activeOrder.SightX, 0, activeOrder.SightZ)
            else
                -- Order disappeared and no enemy ship -> abort sail cleanly
                break
            end

            local flatDiff = Vector3.new(targetPos.X - mp.X, 0, targetPos.Z - mp.Z)
            local dist = flatDiff.Magnitude

            -- Stuck detector while cruising
            if (mp - lastProgressPos).Magnitude >= 14 then
                lastProgressPos = mp
                lastProgressAt = os.clock()
            elseif dist > 165 and os.clock() - lastProgressAt > 4.5 and os.clock() > reverseUntil then
                reverseUntil = os.clock() + 1.8
                lastProgressAt = os.clock()
            end

            local cf = myBase.CFrame
            local fwd = Vector3.new(cf.LookVector.X, 0, cf.LookVector.Z)
            local right = Vector3.new(cf.RightVector.X, 0, cf.RightVector.Z)
            fwd = fwd.Magnitude > 0.01 and fwd.Unit or Vector3.zAxis
            right = right.Magnitude > 0.01 and right.Unit or Vector3.xAxis

            local steer, throttle = 0, 1
            if os.clock() < reverseUntil then
                S.ship.status = "Unsticking ship..."
                steer, throttle = 1, -1
            elseif enemyBase and dist <= 165 then
                S.ship.phase = "Boarding"
                local ep = enemyBase.Position
                local rawDist = Vector3.new(ep.X - mp.X, 0, ep.Z - mp.Z).Magnitude
                local eFwd = Vector3.new(enemyBase.CFrame.LookVector.X, 0, enemyBase.CFrame.LookVector.Z)
                eFwd = eFwd.Magnitude > 0.01 and eFwd.Unit or fwd
                local relVel = (myBase.AssemblyLinearVelocity - enemyBase.AssemblyLinearVelocity).Magnitude
                local toEn = Vector3.new(ep.X - mp.X, 0, ep.Z - mp.Z)
                local toEnDir = toEn.Magnitude > 0.1 and toEn.Unit or fwd

                if rawDist < 120 then
                    -- Match heading alongside enemy ship for clean BoardingRules.Verdict!
                    local alignR = right:Dot(eFwd)
                    if alignR > 0.10 then steer = 1 elseif alignR < -0.10 then steer = -1 else steer = 0 end
                    throttle = (relVel > 55 and fwd:Dot(toEnDir) > 0) and 0 or ((rawDist < 95 and relVel < 58) and 0 or 1)
                else
                    local rDot = right:Dot(toEnDir)
                    local fDot = fwd:Dot(toEnDir)
                    if rDot > 0.08 or (fDot < 0 and rDot >= 0) then steer = 1
                    elseif rDot < -0.08 or (fDot < 0 and rDot < 0) then steer = -1 end
                    throttle = 1
                end

                local eBid = enemyBoat:GetAttribute("BoatId") or enemyBoat.Name
                S.ship.status = string.format("Boarding %s (%dm)", tostring(enemyBoat:GetAttribute("ShipName") or eBid), math.floor(rawDist))
                if rawDist < 190 and (os.clock() - lastBoardTryAt) >= 0.6 then
                    lastBoardTryAt = os.clock()
                    if boatEventRemote then
                        pcall(function() boatEventRemote:FireServer("Board", eBid) end)
                    end
                end
            else
                S.ship.phase = "Sail"
                local dir = flatDiff.Magnitude > 0.1 and flatDiff.Unit or fwd
                local rDot = right:Dot(dir)
                local fDot = fwd:Dot(dir)
                if rDot > 0.08 or (fDot < 0 and rDot >= 0) then steer = 1
                elseif rDot < -0.08 or (fDot < 0 and rDot < 0) then steer = -1 end
                throttle = 1
                S.ship.status = string.format("Sailing to %s (%dm)", enemyBase and "Enemy Ship" or "Sighting", math.floor(dist))
                if S.ship.useBoost and dist > 165 and (os.clock() - lastBoostAt) >= 1.0 and boatEventRemote then
                    lastBoostAt = os.clock()
                    pcall(function() boatEventRemote:FireServer("Boost", true) end)
                end
            end

            shipSendHelm(steer, throttle)
            task.wait(0.14)
        end

        shipResetHelm()
        if not keepGoing() then return end

        if not lashed or not enemyBoat or not enemyBoat.Parent then
            -- Enemy ship may have sunk; loot any order chest & restart cycle
            shipLootRewards(enemyBoat, enemyBoat and enemyBoat:GetAttribute("BoatId"), orderId, myBoat, cycleStartServerTime, keepGoing)
            task.wait(2.0)
            return
        end
    end

    -- PHASE 5b: Dismount Helm & Swing Across onto Enemy Ship
    local enemyBoatId = enemyBoat:GetAttribute("BoatId") or enemyBoat.Name
    if enemyBoat:GetAttribute("BoardingState") ~= "Taken" then
        S.ship.phase = "Swing"
        S.ship.status = "Swinging onto enemy ship..."
        char = getChar()
        if char and char:GetAttribute("ServerState") == "Boat" and boatEventRemote then
            shipResetHelm()
            pcall(function() boatEventRemote:FireServer("BoatDismount") end)
            task.wait(0.35)
        end
        if boatEventRemote then
            pcall(function() boatEventRemote:FireServer("Swing", enemyBoatId) end)
        end
        task.wait(1.35)
    end

    -- PHASE 6: Auto Farm All Enemy Crew & Captain From Underneath
    if keepGoing() and enemyBoat and enemyBoat.Parent and enemyBoat:GetAttribute("BoardingState") ~= "Taken" then
        S.ship.phase = "Combat"
        char = getChar()
        if char and S.ship.autoEquipWeapon then
            S._ensureWeaponEquipped(char)
        end

        local combatDeadline = os.clock() + 180
        local lastAttackAt = 0
        local lastShipSkillAt = 0
        local noTargetSince = nil

        while keepGoing() and os.clock() < combatDeadline do
            if not enemyBoat or not enemyBoat.Parent then break end
            char = getChar()
            hrp = getHRP(char)
            hum = getHum(char)
            if not char or not hrp or not hum or hum.Health <= 0 then break end

            local bState = enemyBoat:GetAttribute("BoardingState")
            local choiceAttr = LocalPlayer:GetAttribute("BoardingChoice")
            local target = findNearestDeckEnemy(enemyBoat, enemyBoatId)

            if (bState == "Taken" or (type(choiceAttr) == "string" and choiceAttr ~= "")) and not target then
                break
            end
            if enemyBoat:GetAttribute("Sinking") == true and not target then
                break
            end

            -- Optional Heal In Sky if HP drops low
            if S.farm.healInSky and hum.MaxHealth > 0 then
                local hpPct = (hum.Health / hum.MaxHealth) * 100
                if hpPct <= (S.farm.healThreshold or 35) then
                    S.farm.healingNow = true
                elseif S.farm.healingNow and hpPct >= 85 then
                    S.farm.healingNow = false
                end
                if S.farm.healingNow then
                    S.ship.status = string.format("Sky Heal (%.0f%%)...", hpPct)
                    setUnderHold(CFrame.new(hrp.Position.X, math.max(hrp.Position.Y, 240), hrp.Position.Z))
                    task.wait(0.25)
                    continue
                end
            else
                S.farm.healingNow = false
            end

            if target then
                noTargetSince = nil
                local tHrp = target:FindFirstChild("HumanoidRootPart")
                local tHum = target:FindFirstChildOfClass("Humanoid")
                if tHrp then
                    local depth = math.clamp(S.ship.underDepth or 8.2, 5.0, 14.0)
                    local lookDir = tHrp.CFrame.LookVector
                    local horiz = Vector3.new(lookDir.X, 0, lookDir.Z)
                    local upDir = horiz.Magnitude > 0.01 and -horiz.Unit or -Vector3.zAxis
                    local holdPos = tHrp.Position + Vector3.new(0, -depth, 0)
                    setUnderHold(CFrame.lookAt(holdPos, tHrp.Position, upDir))

                    local mobLabel = tostring(target:GetAttribute("IngameName") or target.Name)
                    local hpVal = tHum and math.floor(tHum.Health) or 0
                    S.ship.status = string.format("Under-Farming: %s (%d HP)", mobLabel, hpVal)

                    if (os.clock() - lastAttackAt) >= (S.farm.fastM1 and 0.04 or 0.15) then
                        lastAttackAt = os.clock()
                        if isEntityDowned(target) then
                            fireCharRemote("Execute")
                        else
                            if S.farm.fastM1 and S._fastM1 then
                                S._fastM1.markCombat(0.45)
                                S._fastM1.firePulse(char, 0.035)
                            else
                                local equipped = char:GetAttribute("Equipped") == true
                                if equipped then
                                    fireCharRemote("Toolbar", "Attack", true, false, false)
                                    task.wait(0.035)
                                    fireCharRemote("Toolbar", "M1", false)
                                else
                                    fireCharRemote("Attack", true, false, false, nil, false, nil, nil)
                                    task.wait(0.035)
                                    fireCharRemote("Attack", false)
                                end
                            end
                            if S.farm.autoCritical then
                                fireCharRemote("Critical", true)
                                task.wait(0.03)
                                fireCharRemote("Critical", false)
                            end
                            if S.ship.useSkills and (os.clock() - lastShipSkillAt) >= (S.farm.skillInterval or 1.4) then
                                lastShipSkillAt = os.clock()
                                useToolbarSkills()
                            end
                        end
                    end
                end
            else
                -- Wait safely under deck for captain wave or BoardingState == "Taken"
                noTargetSince = noTargetSince or os.clock()
                local eBase = enemyBoat.PrimaryPart or enemyBoat:FindFirstChild("Base")
                if eBase then
                    setUnderHold(CFrame.new(eBase.Position + Vector3.new(0, 10, 0)))
                end
                S.ship.status = "Waiting for next crew / Taken..."
                if os.clock() - noTargetSince > 8.0 then
                    break
                end
                task.wait(0.2)
            end
            RunService.Heartbeat:Wait()
        end
        S.farm.healingNow = false
    end

    if not keepGoing() then
        releaseUnderHoldSafely(nil)
        return
    end

    -- PHASE 7: Loot Deck Chest + Pick Boarding Choice + Loot Sea HuntOrder Chest
    S.ship.phase = "Loot"
    local gotChests = shipLootRewards(enemyBoat, enemyBoatId, orderId, myBoat, cycleStartServerTime, keepGoing)
    S.ship.cycles = S.ship.cycles + 1
    S.ship.activeOrder = nil

    if not keepGoing() then return end

    -- PHASE 8: Wait Loop Delay (Default 10s), Then Repeat Full Loop!
    S.ship.phase = "Wait"
    local waitSecs = math.max(1, tonumber(S.ship.loopDelay) or 10)
    local waitEnd = os.clock() + waitSecs
    while os.clock() < waitEnd do
        if not keepGoing() then return end
        local rem = math.max(0, waitEnd - os.clock())
        S.ship.status = string.format("Done (+%d chest)! Next in %.1fs", gotChests, rem)
        task.wait(0.25)
    end
end)

S._ship = {
    resetHelm = shipResetHelm,
    getBoatValues = getShipBoatDropdownValues,
    glideToDock = safeGlideToHarbourDock,
    recallAndSpawn = shipRecallAndSpawnAtDock,
}
end)()

-- ============================================================================
-- AUTO ISLAND BOSS ENGINE (MULTI-ISLAND STREAM HOP -> UNDER-FARM BOSS -> LOOT WAR CHEST -> LOOP/HOP)
-- ============================================================================
;(function()
local ISLAND_BOSS_DEFS = {
    {
        name = "Bandit King",
        island = "Goa Kingdom",
        mobTypes = { BanditKing = true },
        sigilTypes = { ["Bandit King"] = true, BanditKing = true },
        spots = { Vector3.new(-1380, 19, -1561), Vector3.new(-1750, 35, -750) },
    },
    {
        name = "Incidious",
        island = "Goa Kingdom",
        mobTypes = { IncidiousBoss = true, Incidious = true },
        sigilTypes = { Incidious = true, IncidiousBoss = true },
        spots = { Vector3.new(-1141, 74, -150), Vector3.new(-1106, 40, -878) },
    },
    {
        name = "Axe-Hand Morgan",
        island = "Shells Town",
        mobTypes = { ["Axe Hand"] = true, MorganStory = true, AxeHandMorgan = true },
        sigilTypes = { ["Axe Hand"] = true, ["Axe-Hand Morgan"] = true },
        spots = { Vector3.new(-8359, 161, 273), Vector3.new(-8190, 160, 78), Vector3.new(-8633, 149, -345) },
    },
    {
        name = "Saw-Tooth Arlong",
        island = "Arlong Park",
        mobTypes = { Arlong = true, SawToothArlong = true, ArlongBoss = true },
        sigilTypes = { Arlong = true, ["Saw-Tooth Arlong"] = true, SawToothArlong = true },
        spots = { Vector3.new(-5655, 12, -5815), Vector3.new(-5800, 20, -5400), Vector3.new(-5490, 3, -4449) },
    },
    {
        name = "Captain Smoker",
        island = "Loguetown",
        mobTypes = { Smoker = true, CaptainSmoker = true, WhiteHunter = true },
        sigilTypes = { Smoker = true, ["Captain Smoker"] = true, ["The White Hunter"] = true },
        spots = { Vector3.new(6039, 28, 950), Vector3.new(5903, 28, 851), Vector3.new(5679, 58, 19), Vector3.new(4991, 154, -189) },
    },
    {
        name = "Hassan",
        island = "Alabasta",
        mobTypes = { AlabastaWarlordBoss = true, Hassan = true, HassanBoss = true },
        sigilTypes = { Hassan = true, AlabastaWarlordBoss = true, ["Hassan Dune"] = true },
        spots = { Vector3.new(-5044, 53, 7070), Vector3.new(-6036, 38, 7422) },
    },
    {
        name = "Crocodile",
        island = "Alabasta",
        mobTypes = { Crocodile = true, SirCrocodile = true, CrocodileBoss = true },
        sigilTypes = { Crocodile = true, ["Sir Crocodile"] = true, ["The Last Blade"] = true },
        spots = { Vector3.new(-7204, 35, 6398), Vector3.new(-7188, 18, 5438), Vector3.new(-5013, 30, 6326) },
    },
    {
        name = "Priest Velis",
        island = "Skypiea",
        mobTypes = { SkypieaPriestVelis = true },
        sigilTypes = { ["Priest Velis"] = true, SkypieaPriestVelis = true },
        spots = { Vector3.new(-6220, 4669, -3772) },
    },
    {
        name = "Priest Harrow",
        island = "Skypiea",
        mobTypes = { SkypieaPriestHarrow = true },
        sigilTypes = { ["Priest Harrow"] = true, SkypieaPriestHarrow = true },
        spots = { Vector3.new(-7774, 4687, -3958) },
    },
}

local ALL_STRICT_BOSS_MOBTYPES = {}
for _, d in ipairs(ISLAND_BOSS_DEFS) do
    for mt in pairs(d.mobTypes) do
        ALL_STRICT_BOSS_MOBTYPES[mt] = true
    end
end

local function matchesBossDef(m, def)
    if not m or not isMobEntity(m) or not isEntityAlive(m) then return false end
    if S.farm.ignoreOthersPrivate and isForeignPrivateMob(m) then
        return false
    end
    -- STRICT exact MobType match ONLY (never substring IngameName -> zero civilians, zero kroco thugs!)
    local mt = tostring(m:GetAttribute("MobType") or "")
    if mt == "" then return false end
    if def then
        return def.mobTypes[mt] == true
    end
    return ALL_STRICT_BOSS_MOBTYPES[mt] == true
end

local findAliveIslandBoss

local function findAndActivateBossSigil(def, keepGoing)
    if not S.islandBoss.autoActivateSigil or not def then return nil end
    local regions = Workspace:FindFirstChild("Map") and Workspace.Map:FindFirstChild("Regions")
    local region = regions and regions:FindFirstChild(def.island)
    local ppFolder = region and region:FindFirstChild("ProximityPrompts")
    local sigilsFolder = ppFolder and ppFolder:FindFirstChild("Sigils")
    if not sigilsFolder then return nil end

    local targetSigil = nil
    for _, c in ipairs(sigilsFolder:GetChildren()) do
        local st = tostring(c:GetAttribute("SigilType") or c.Name)
        if def.sigilTypes[st] or def.sigilTypes[c.Name] or st:lower() == def.name:lower() then
            targetSigil = c
            break
        end
    end
    -- In "All Island Bosses" mode (or if island only has 1 Sigil), activate any enabled Sigil in this island's Sigils folder!
    if not targetSigil and (S.islandBoss.target == "All Island Bosses" or #sigilsFolder:GetChildren() == 1) then
        for _, c in ipairs(sigilsFolder:GetChildren()) do
            local pTest = c:FindFirstChild("SigilActivate", true) or c:FindFirstChildWhichIsA("ProximityPrompt", true)
            if pTest and pTest.Enabled then
                targetSigil = c
                break
            end
        end
    end
    if not targetSigil then return nil end

    local pp = targetSigil:FindFirstChild("SigilActivate", true) or targetSigil:FindFirstChildWhichIsA("ProximityPrompt", true)
    if not pp or not pp.Enabled then return nil end

    local pos = getModelPosition(targetSigil)
    if not pos then return nil end

    local sigLabel = tostring(targetSigil:GetAttribute("SigilType") or targetSigil.Name)
    S.islandBoss.status = string.format("Activating Sigil: %s...", sigLabel)
    -- Listen for newly summoned boss entity near the sigil in case its MobType isn't in static table yet
    local summonedBoss = nil
    local entsFolder = Workspace:FindFirstChild("Entities")
    local addC = entsFolder and entsFolder.ChildAdded:Connect(function(ch)
        if not Players:GetPlayerFromCharacter(ch) then
            task.defer(function()
                task.wait(0.2)
                if ch and ch.Parent and isMobEntity(ch) and isEntityAlive(ch) then
                    local p = getModelPosition(ch)
                    if p and (p - pos).Magnitude <= 260 and (ch:GetAttribute("BossFatigueMax") ~= nil or matchesBossDef(ch, def)) then
                        summonedBoss = ch
                    end
                end
            end)
        end
    end)

    -- Hold safely 3.2 studs right under the Sigil (within MaxActivationDistance=8, hidden from mobs)
    setUnderHold(CFrame.new(pos - Vector3.new(0, 3.2, 0)))
    task.wait(0.35)

    local holdSec = math.max(0.2, tonumber(pp.HoldDuration) or 0)
    if type(fireproximityprompt) == "function" then
        pcall(fireproximityprompt, pp)
    end
    if holdSec >= 0.5 and pp.Parent and pp.Enabled then
        pcall(function() pp:InputHoldBegin() end)
        local tEnd = os.clock() + holdSec + 0.35
        while os.clock() < tEnd do
            if keepGoing and not keepGoing() then break end
            if not pp.Parent or not pp.Enabled then break end
            setUnderHold(CFrame.new(pos - Vector3.new(0, 3.2, 0)))
            task.wait(0.15)
        end
        pcall(function() pp:InputHoldEnd() end)
    end

    -- Wait up to 4.0s for the summoned boss to appear in Workspace.Entities
    local tWait = os.clock()
    while os.clock() - tWait < 4.0 do
        if keepGoing and not keepGoing() then break end
        local live = findAliveIslandBoss(def) or (summonedBoss and summonedBoss.Parent and isEntityAlive(summonedBoss) and summonedBoss) or nil
        if live then
            if addC then addC:Disconnect() end
            return live
        end
        task.wait(0.25)
    end
    if addC then addC:Disconnect() end
    return findAliveIslandBoss(def) or (summonedBoss and summonedBoss.Parent and isEntityAlive(summonedBoss) and summonedBoss) or nil
end

findAliveIslandBoss = function(def)
    local ents = Workspace:FindFirstChild("Entities")
    if not ents then return nil end
    local hrp = getHRP()
    local refPos = hrp and hrp.Position or Vector3.zero
    local best, bestD = nil, math.huge
    for _, m in ipairs(ents:GetChildren()) do
        if matchesBossDef(m, def) then
            local p = getModelPosition(m)
            local d = p and (p - refPos).Magnitude or math.huge
            if d < bestD then
                bestD = d
                best = m
            end
        end
    end
    return best
end

local function lootBossChestsAround(refPos, killTimeSrv, keepGoing)
    if not refPos then return 0 end
    local minWait = math.max(1, tonumber(S.islandBoss.postKillWait) or 5)
    local maxWait = math.max(minWait + 5, 12)
    local looted = 0
    local seen = {}
    local t0 = os.clock()
    local lastFoundAt = t0

    -- Hold safely right underneath boss death spot while waiting full postKillWait (5s default) for Boss Chest to spawn & looting all!
    setUnderHold(CFrame.new(refPos - Vector3.new(0, 4.5, 0)))

    while os.clock() - t0 < maxWait do
        if keepGoing and not keepGoing() then break end
        local gotPass = 0
        if S.islandBoss.lootChest then
            for _, chest in ipairs(getManagedChests()) do
                if keepGoing and not keepGoing() then break end
                if chest and chest.Parent and not seen[chest] and #getChestLootItems(chest) > 0 then
                    local heldFor = chest:GetAttribute("HeldForUserId")
                    if not (type(heldFor) == "number" and heldFor ~= 0 and heldFor ~= LocalPlayer.UserId) then
                        local cPos = getChestAnchorPos(chest, chest:FindFirstChildWhichIsA("ProximityPrompt", true))
                        local isBossC = chest:GetAttribute("BossLootChest") == true
                        local spawnT = tonumber(chest:GetAttribute("ChestSpawnTime")) or 0
                        local near = cPos and (cPos - refPos).Magnitude <= 260
                        if near and (isBossC or heldFor == LocalPlayer.UserId or spawnT >= (killTimeSrv - 10)) then
                            seen[chest] = true
                            S.islandBoss.status = string.format("Looting Boss Chest (#%d)...", looted + 1)
                            if stealthUnderLootChest(chest, keepGoing) then
                                looted = looted + 1
                                gotPass = gotPass + 1
                                S.islandBoss.chestsLooted = S.islandBoss.chestsLooted + 1
                            elseif chest.Parent and #getChestLootItems(chest) > 0 then
                                seen[chest] = nil
                            end
                        end
                    end
                end
            end
        end

        local elapsed = os.clock() - t0
        if gotPass > 0 then
            lastFoundAt = os.clock()
        else
            setUnderHold(CFrame.new(refPos - Vector3.new(0, 4.5, 0)))
            local rem = math.max(0, minWait - elapsed)
            if rem > 0 then
                S.islandBoss.status = string.format("Waiting Boss Chest (%.1fs | +%d)", rem, looted)
            elseif (os.clock() - lastFoundAt) >= 1.8 then
                break
            else
                S.islandBoss.status = string.format("Checking extra chest (+%d)...", looted)
            end
        end
        task.wait(0.25)
    end
    return looted
end

local function fightIslandBossUnder(boss, bossLabel, keepGoing)
    local char = getChar()
    if char and S.islandBoss.autoEquipWeapon then
        S._ensureWeaponEquipped(char)
    end

    local lastBossPos = getModelPosition(boss)
    local lastHitAt = 0
    local lastSkillAt = 0
    local deadline = os.clock() + 240
    local killed = false

    local unconsciousSince = nil
    while keepGoing() and os.clock() < deadline do
        char = getChar()
        local hrp = getHRP(char)
        local hum = getHum(char)
        if not char or not hrp or not hum or hum.Health <= 0 then break end

        local bState = boss and boss.Parent and boss:GetAttribute("ServerState") or nil
        if bState == "Unconscious" then
            unconsciousSince = unconsciousSince or os.clock()
            local mPos = getModelPosition(boss)
            if mPos then
                lastBossPos = mPos
                setUnderHold(CFrame.new(mPos + Vector3.new(0, 2.2, 2.0)))
                S.islandBoss.status = string.format("Executing %s...", bossLabel)
                fireCharRemote("Execute")
            end
            if (os.clock() - unconsciousSince) >= 3.0 then
                killed = true
                break
            end
            task.wait(0.2)
            continue
        end
        unconsciousSince = nil

        if not boss or not boss.Parent or not isEntityAlive(boss) then
            killed = true
            break
        end

        local tHrp = boss:FindFirstChild("HumanoidRootPart")
        local tHum = boss:FindFirstChildOfClass("Humanoid")
        if tHrp then lastBossPos = tHrp.Position end

        -- Sky Heal protection if HP drops below threshold
        if S.farm.healInSky and hum.MaxHealth > 0 then
            local hpPct = (hum.Health / hum.MaxHealth) * 100
            if hpPct <= (S.farm.healThreshold or 35) then
                S.farm.healingNow = true
            elseif S.farm.healingNow and hpPct >= 85 then
                S.farm.healingNow = false
            end
            if S.farm.healingNow then
                S.islandBoss.status = string.format("Sky Heal (%.0f%%)...", hpPct)
                setUnderHold(CFrame.new(hrp.Position.X, math.max(hrp.Position.Y, 240), hrp.Position.Z))
                task.wait(0.25)
                continue
            end
        else
            S.farm.healingNow = false
        end

        if tHrp then
            local depth = math.clamp(S.islandBoss.underDepth or 8.5, 5.0, 15.0)
            local lookDir = tHrp.CFrame.LookVector
            local horiz = Vector3.new(lookDir.X, 0, lookDir.Z)
            local upDir = horiz.Magnitude > 0.01 and -horiz.Unit or -Vector3.zAxis
            local holdPos = tHrp.Position + Vector3.new(0, -depth, 0)
            setUnderHold(CFrame.lookAt(holdPos, tHrp.Position, upDir))

            local hpCur = tHum and math.floor(tHum.Health) or 0
            local hpMax = tHum and math.floor(tHum.MaxHealth) or 0
            S.islandBoss.status = string.format("Fighting %s (%d/%d HP)", bossLabel, hpCur, hpMax)

            if (os.clock() - lastHitAt) >= (S.farm.fastM1 and 0.04 or 0.14) then
                lastHitAt = os.clock()
                if boss:GetAttribute("ServerState") == "Unconscious" then
                    fireCharRemote("Execute")
                else
                    if S.farm.fastM1 and S._fastM1 then
                        S._fastM1.markCombat(0.45)
                        S._fastM1.firePulse(char, 0.035)
                    else
                        local equipped = char:GetAttribute("Equipped") == true
                        if equipped then
                            fireCharRemote("Toolbar", "Attack", true, false, false)
                            task.wait(0.035)
                            fireCharRemote("Toolbar", "M1", false)
                        else
                            fireCharRemote("Attack", true, false, false, nil, false, nil, nil)
                            task.wait(0.035)
                            fireCharRemote("Attack", false)
                        end
                    end
                    if S.farm.autoCritical then
                        fireCharRemote("Critical", true)
                        task.wait(0.03)
                        fireCharRemote("Critical", false)
                    end
                    if S.islandBoss.useSkills and (os.clock() - lastSkillAt) >= (S.farm.skillInterval or 1.4) then
                        lastSkillAt = os.clock()
                        useToolbarSkills()
                    end
                end
            end
        end
        RunService.Heartbeat:Wait()
    end

    S.farm.healingNow = false
    return killed, lastBossPos
end

local ibHopRequested = false

spawnLoop("AutoIslandBoss", function()
    if not S.islandBoss.enabled or S.ship.enabled or S.outpost.enabled or S.story.enabled then
        if S.islandBoss.status ~= "Idle" then
            S.islandBoss.status = "Idle"
            ibHopRequested = false
            if underHoldCF and not S.outpost.enabled and not S.world.autoHopLoot and not S.ship.enabled and not S.story.enabled then
                releaseUnderHoldSafely(nil)
            end
        end
        task.wait(0.3)
        return
    end

    local keepGoing = function()
        return S.live and not S.unloading and S.islandBoss.enabled and not S.ship.enabled and not S.outpost.enabled and not S.story.enabled
    end
    local char = getChar()
    local hrp = getHRP(char)
    local hum = getHum(char)
    if not char or not hrp or not hum or hum.Health <= 0 then
        S.islandBoss.status = "Waiting for respawn..."
        task.wait(0.6)
        return
    end

    -- Build target list for this pass
    local targets = {}
    if S.islandBoss.target == "All Island Bosses" then
        targets = ISLAND_BOSS_DEFS
    else
        for _, def in ipairs(ISLAND_BOSS_DEFS) do
            if def.name == S.islandBoss.target then
                table.insert(targets, def)
                break
            end
        end
        if #targets == 0 then targets = ISLAND_BOSS_DEFS end
    end

    local killedThisPass = 0
    for _, def in ipairs(targets) do
        if not keepGoing() then return end

        -- Check if target boss is already streamed in right now
        local boss = findAliveIslandBoss(def)
        if not boss then
            for _, spot in ipairs(def.spots) do
                if not keepGoing() then return end
                S.islandBoss.status = string.format("Scanning %s (%s)...", def.name, def.island)
                setUnderHold(CFrame.new(spot - Vector3.new(0, 8, 0)))
                local streamWait = math.clamp(S.world.islandStreamWait or 1.6, 0.8, 3.5)
                local t0 = os.clock()
                while os.clock() - t0 < streamWait do
                    if not keepGoing() then return end
                    boss = findAliveIslandBoss(def)
                    if not boss and S.islandBoss.target == "All Island Bosses" then
                        boss = findAliveIslandBoss(nil)
                    end
                    if boss then break end
                    task.wait(0.2)
                end
                if not boss and S.islandBoss.autoActivateSigil then
                    boss = findAndActivateBossSigil(def, keepGoing) or findAliveIslandBoss(def)
                end
                if boss then break end
            end
        end

        if boss and keepGoing() then
            local label = tostring(boss:GetAttribute("IngameName") or def.name)
            local killStartSrv = Workspace:GetServerTimeNow()
            local died, diePos = fightIslandBossUnder(boss, label, keepGoing)
            if died and keepGoing() then
                killedThisPass = killedThisPass + 1
                S.islandBoss.killed = S.islandBoss.killed + 1
                local gotChests = lootBossChestsAround(diePos, killStartSrv, keepGoing)
                S.islandBoss.status = string.format("Defeated %s (+%d chest)!", label, gotChests)
                task.wait(0.5)
            end
        end
    end

    if not keepGoing() then return end

    if killedThisPass == 0 then
        if S.islandBoss.serverHopIfAllDead and not ibHopRequested then
            ibHopRequested = true
            S.islandBoss.status = "All bosses dead — hopping server..."
            if S.library then S.library:Notify("All Island Bosses on cooldown — hopping server...", 3) end
            hopToPublicServer()
            task.wait(3.0)
            return
        end
        local delaySec = math.max(2, tonumber(S.islandBoss.cycleDelay) or 5)
        local endAt = os.clock() + delaySec
        while os.clock() < endAt and keepGoing() do
            S.islandBoss.status = string.format("All bosses on CD — rescan in %.0fs", math.max(0, endAt - os.clock()))
            task.wait(0.35)
        end
    else
        ibHopRequested = false
    end
end)

S._islandBoss = {
    getTargetValues = function()
        local vals = { "All Island Bosses" }
        for _, def in ipairs(ISLAND_BOSS_DEFS) do
            table.insert(vals, def.name)
        end
        return vals
    end,
}
end)()

