-- ============================================================================
-- SERVER HOP, UTILITY MONITORS, DEALER, AUTO EAT, TP BACK & WEBHOOKS
-- ============================================================================
local lastDeathCF = nil
local lastEatAttemptAt = 0
local lastDealerStockSig = ""
local alertedMythics = setmetatable({}, { __mode = "k" })
local savedPromptHold = setmetatable({}, { __mode = "k" })
local CREATOR_GROUP_ID = 34223726

local function sendWebhookNotice(title, desc, colorDec)
    local url = tostring(S.safety.webhookUrl or "")
    if url == "" or not url:find("^https?://") then return end
    local reqFn = request or http_request or (syn and syn.request) or (http and http.request)
    if type(reqFn) ~= "function" then return end
    task.spawn(function()
        pcall(function()
            local body = HttpService:JSONEncode({
                embeds = {{
                    title = tostring(title),
                    description = tostring(desc),
                    color = tonumber(colorDec) or 5793266,
                }},
            })
            reqFn({
                Url = url,
                Method = "POST",
                Headers = { ["Content-Type"] = "application/json" },
                Body = body,
            })
        end)
    end)
end

local function hopToPublicServer()
    local curJob = game.JobId
    local ok, body = pcall(function()
        return game:HttpGet("https://games.roblox.com/v1/games/" .. tostring(game.PlaceId) .. "/servers/Public?sortOrder=Asc&limit=50")
    end)
    if not ok or type(body) ~= "string" then
        return false, "Server list request failed"
    end
    local okDec, data = pcall(HttpService.JSONDecode, HttpService, body)
    if not okDec or type(data) ~= "table" or type(data.data) ~= "table" then
        return false, "Invalid server list JSON"
    end
    local picked = nil
    for _, srv in ipairs(data.data) do
        if type(srv) == "table" and srv.id and srv.id ~= curJob and (tonumber(srv.playing) or 0) < (tonumber(srv.maxPlayers) or 0) - 1 then
            picked = srv
            break
        end
    end
    if not picked then
        for _, srv in ipairs(data.data) do
            if type(srv) == "table" and srv.id and srv.id ~= curJob and (tonumber(srv.playing) or 0) < (tonumber(srv.maxPlayers) or 0) then
                picked = srv
                break
            end
        end
    end
    if not picked then
        return false, "No open server found"
    end
    TeleportService:TeleportToPlaceInstance(game.PlaceId, picked.id, LocalPlayer)
    return true, picked.id
end
API.ServerHop = hopToPublicServer

local function applyInstantPrompt(pp)
    if not pp or not pp:IsA("ProximityPrompt") then return end
    if S.movement.instantPrompts then
        if savedPromptHold[pp] == nil then
            savedPromptHold[pp] = pp.HoldDuration
        end
        pp.HoldDuration = 0
    elseif savedPromptHold[pp] ~= nil then
        pp.HoldDuration = savedPromptHold[pp]
        savedPromptHold[pp] = nil
    end
end

local function refreshAllPrompts()
    for _, d in ipairs(Workspace:GetDescendants()) do
        if d:IsA("ProximityPrompt") then
            applyInstantPrompt(d)
        end
    end
end

addConn(Workspace.DescendantAdded:Connect(function(d)
    if S.live and not S.unloading and S.movement.instantPrompts and d:IsA("ProximityPrompt") then
        applyInstantPrompt(d)
    end
end))

-- TP Back On Death watcher
local function hookDeathWatcher(char)
    if not char then return end
    local hum = char:WaitForChild("Humanoid", 8)
    local hrp = char:WaitForChild("HumanoidRootPart", 8)
    if not hum then return end
    addConn(hum.Died:Connect(function()
        if hrp and hrp.Parent then
            lastDeathCF = hrp.CFrame
        end
    end))
end
if LocalPlayer.Character then task.spawn(hookDeathWatcher, LocalPlayer.Character) end
addConn(LocalPlayer.CharacterAdded:Connect(function(newChar)
    if not S.live or S.unloading then return end
    task.spawn(hookDeathWatcher, newChar)
    if S.movement.tpBackOnDeath and lastDeathCF then
        local targetCF = lastDeathCF
        lastDeathCF = nil
        task.spawn(function()
            local newHrp = newChar:WaitForChild("HumanoidRootPart", 10)
            if newHrp and S.live and not S.unloading and S.movement.tpBackOnDeath then
                task.wait(0.65)
                moveToCFrame(targetCF + Vector3.new(0, 4, 0), true)
            end
        end)
    end
end))

-- Auto Eat, Staff Detector, Fruit Dealer Watcher & Nearby Retreat Loop
spawnLoop("UtilityMonitor", function()
    local char = getChar()
    local hrp = getHRP(char)
    local hum = getHum(char)

    -- Keep death location fresh while alive just in case Humanoid dies abruptly
    if hrp and hum and hum.Health > 0 and not S.farm.healingNow then
        lastDeathCF = hrp.CFrame
    end

    -- Global Auto Execute / Marine Auto Arrest (even outside Auto Farm)
    if (S.farm.autoExecute or (S._faction.isMarine() and S.faction.autoArrestDownedPirates)) and hrp and hum and hum.Health > 0 and not S.farm.enabled and not S.farm.autoBoss then
        local ent = Workspace:FindFirstChild("Entities")
        if ent then
            for _, m in ipairs(ent:GetChildren()) do
                local st = m:GetAttribute("ServerState")
                if st == "Unconscious" or st == "KnockedDown" then
                    local mp = getModelPosition(m)
                    if mp and (mp - hrp.Position).Magnitude <= 14 then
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

    -- Auto Eat when Hunger < 35
    if S.movement.autoEat and char and hum and hum.Health > 0 and (os.clock() - lastEatAttemptAt >= 3.0) then
        local hunger = tonumber(char:GetAttribute("Hunger"))
        if hunger and hunger < 35 then
            local inv = ClientData and ClientData.Inventory
            if inv and type(inv.Items) == "table" then
                local chosenId, chosenName = nil, nil
                for id, item in pairs(inv.Items) do
                    if type(item) == "table" and (item.Name == "Food" or item.Type == "Consumable") then
                        local fd = type(item.MetaData) == "table" and item.MetaData.FoodData
                        if type(fd) ~= "table" or fd.Cooked ~= false or fd.Plated == true then
                            chosenId = id
                            chosenName = (type(item.MetaData) == "table" and item.MetaData.DisplayName) or item.Name
                            break
                        elseif not chosenId then
                            chosenId = id
                            chosenName = (type(item.MetaData) == "table" and item.MetaData.DisplayName) or item.Name
                        end
                    end
                end
                if chosenId then
                    lastEatAttemptAt = os.clock()
                    fireCharRemote("Toolbar", "Equip", chosenId, false, nil, false, false)
                    task.wait(0.25)
                    fireCharRemote("Toolbar", "Attack", true, false, false)
                    task.wait(0.08)
                    fireCharRemote("Toolbar", "M1", false)
                    if S.library then
                        S.library:Notify("Auto Eat: " .. tostring(chosenName), 2)
                    end
                end
            end
        end
    end

    -- Hide local HUD name if requested
    if S.esp.nameSpoof then
        local pg = LocalPlayer:FindFirstChild("PlayerGui")
        if pg then
            for _, d in ipairs(pg:GetDescendants()) do
                if d:IsA("TextLabel") and d.Text:find(LocalPlayer.Name, 1, true) then
                    if not d:IsDescendantOf(S.library and S.library.ScreenGui or pg) then
                        d.Text = d.Text:gsub(LocalPlayer.Name, "PrivateUser")
                    end
                end
            end
        end
    end

    -- Staff Detection (Group 34223726)
    if S.safety.staffDetect then
        for _, plr in ipairs(Players:GetPlayers()) do
            if plr ~= LocalPlayer and not S.safety.alertedStaff[plr.UserId] then
                local okR, rank = pcall(plr.GetRankInGroup, plr, CREATOR_GROUP_ID)
                if okR and type(rank) == "number" and rank >= 50 then
                    S.safety.alertedStaff[plr.UserId] = true
                    local okRole, role = pcall(plr.GetRoleInGroup, plr, CREATOR_GROUP_ID)
                    local msg = string.format("%s [%s, Rank %d]", plr.Name, tostring(okRole and role or "Staff"), rank)
                    if S.library then
                        S.library:Notify("Staff Detected: " .. msg, 6)
                    end
                    if S.safety.webhookStaff then
                        sendWebhookNotice("Staff Detected", msg, 15158332)
                    end
                    if S.safety.staffAction == "Notify + Stop" or S.safety.staffAction == "Notify + Hop" then
                        API.StopAllAutomations("Staff Detected: " .. msg)
                    end
                    if S.safety.staffAction == "Notify + Hop" then
                        hopToPublicServer()
                    end
                end
            end
        end
    end

    -- Nearby Player Auto-Retreat while farming
    if S.safety.nearbyRetreat and hrp and (S.farm.enabled or S.farm.autoBoss) and not S.farm.healingNow then
        local range = tonumber(S.safety.nearbyRange) or 90
        for _, plr in ipairs(Players:GetPlayers()) do
            if plr ~= LocalPlayer and plr.Character then
                local op = getModelPosition(plr.Character)
                if op and (op - hrp.Position).Magnitude <= range then
                    cancelMove()
                    hrp.CFrame = CFrame.new(hrp.Position + Vector3.new(0, 140, 0))
                    if S.library then
                        S.library:Notify("Retreated from nearby player: " .. plr.Name, 2.5)
                    end
                    break
                end
            end
        end
    end

    -- Fruit Dealer stock monitor + Auto Buy
    local fdFolder = ReplicatedStorage:FindFirstChild("ShopData")
        and ReplicatedStorage.ShopData:FindFirstChild("FruitDealer")
        and ReplicatedStorage.ShopData.FruitDealer:FindFirstChild("Devil Fruits")
    if fdFolder then
        local inStock = {}
        for _, it in ipairs(fdFolder:GetChildren()) do
            if (it:IsA("ValueBase") and (tonumber(it.Value) or 0) > 0) or (not it:IsA("ValueBase")) then
                table.insert(inStock, it.Name)
            end
        end
        table.sort(inStock)
        local sig = table.concat(inStock, ", ")
        S.world.dealerStatus = (#inStock > 0) and sig or "Empty"
        if sig ~= "" and sig ~= lastDealerStockSig then
            lastDealerStockSig = sig
            if S.world.dealerAlert then
                if S.library then
                    S.library:Notify("Fruit Dealer Stock: " .. sig, 5)
                end
                if S.safety.webhookDealer then
                    sendWebhookNotice("Fruit Dealer Restocked", sig, 10181046)
                end
            end
            if S.world.dealerAutoBuy then
                local sr = Remotes:FindFirstChild("StoreRequest")
                if sr and sr:IsA("RemoteFunction") then
                    local want = S.world.dealerWantedFruit or "Any Mythic/Legendary"
                    for _, fruitName in ipairs(inStock) do
                        local match = (fruitName == want)
                            or (want == "Any Mythic/Legendary" and (fruitName == "Tremor Fruit" or fruitName == "Light Fruit" or fruitName == "Surgeon Fruit"))
                        if match then
                            pcall(function() sr:InvokeServer("FruitDealer", fruitName) end)
                            if S.library then
                                S.library:Notify("Fruit Dealer Auto Buy: " .. fruitName, 4)
                            end
                            break
                        end
                    end
                end
            end
        end
    end

    -- Rare World Fruit / Mythic Chest Webhook notification
    if tostring(S.safety.webhookUrl or "") ~= "" then
        if S.safety.webhookFruits then
            local wf = Workspace:FindFirstChild("WorldFruits")
            if wf then
                for _, f in ipairs(wf:GetChildren()) do
                    local isDF = (S._fruitNotifier and S._fruitNotifier.isDevilFruit) and S._fruitNotifier.isDevilFruit(f:GetAttribute("FruitName") or f.Name, f, "WorldFruit")
                    if isDF and not alertedMythics[f] then
                        alertedMythics[f] = true
                        sendWebhookNotice("Devil Fruit Spawned", tostring(f:GetAttribute("FruitName") or f.Name), 3066993)
                    end
                end
            end
        end
        if S.safety.webhookChests then
            for _, c in ipairs(getManagedChests()) do
                if not alertedMythics[c] and tostring(c:GetAttribute("ChestRarity") or "") == "Mythic" then
                    alertedMythics[c] = true
                    sendWebhookNotice("Mythic Chest Spawned", c.Name, 15844367)
                end
            end
        end
    end

    task.wait(1.5)
end)

-- Anti-AFK
addConn(LocalPlayer.Idled:Connect(function()
    if S.safety.antiAFK and S.live and not S.unloading then
        pcall(function()
            VirtualUser:CaptureController()
            VirtualUser:ClickButton2(Vector2.new())
        end)
    end
end))

-- ============================================================================
-- DEVIL FRUIT NOTIFIER ENGINE (WORLD FRUITS + FIND EVENT + SERVER ALERTS + FLOATING HUD)
-- ============================================================================
;(function()
local SoundService = game:GetService("SoundService")
local notifiedKeys = {}
local bannerGui, bannerFrame, bannerTitle, bannerSub, bannerActiveRec = nil, nil, nil, nil, nil
local FruitDataMod
pcall(function()
    FruitDataMod = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("Shared"):WaitForChild("FruitData"))
end)

local DEVIL_FRUIT_SET = {
    rubber = true, flame = true, bomb = true, surgeon = true, string = true,
    barrier = true, light = true, wolf = true, ice = true, tremor = true,
}
if type(FruitDataMod) == "table" and type(FruitDataMod.Fruits) == "table" then
    for k in pairs(FruitDataMod.Fruits) do
        if type(k) == "string" and k ~= "" then
            DEVIL_FRUIT_SET[k:lower()] = true
        end
    end
end

local function isRealDevilFruit(name, inst, source)
    if source == "Find" or source == "ServerAlert" then
        return true
    end
    if inst and inst.Parent then
        if inst:GetAttribute("IsDevilFruit") == true or inst:GetAttribute("DevilFruit") == true then
            return true
        end
        local pp = inst:FindFirstChildWhichIsA("ProximityPrompt", true)
        if pp and tostring(pp.ObjectText):lower():find("devil fruit", 1, true) then
            return true
        end
    end
    if type(name) == "string" and name ~= "" then
        local low = name:lower():gsub("^worldfruit_", ""):gsub("_[%x%-]+$", "")
        local clean = low:gsub("%s*devil%s*fruit$", ""):gsub("%s*fruit$", ""):match("^%s*(.-)%s*$")
        if DEVIL_FRUIT_SET[clean] or DEVIL_FRUIT_SET[low] then
            return true
        end
        if low:find("devil fruit", 1, true) then
            return true
        end
    end
    -- Reject ordinary grove / food fruits (Mango, Orange, Apple, Banana, etc.)
    if inst and inst.Parent and inst:GetAttribute("GroveFruit") == true then
        return false
    end
    return false
end

local function resolveNearestIslandName(pos)
    if typeof(pos) ~= "Vector3" then return "Unknown Sea" end
    local bestName, bestDist = "Open Sea", math.huge
    for _, isl in ipairs(HOP_ISLANDS) do
        local p = getRegionPosition(isl.name) or isl.pos
        if p then
            local d = (p - pos).Magnitude
            if d < bestDist then
                bestDist = d
                bestName = isl.name
            end
        end
    end
    local regions = Workspace:FindFirstChild("Map") and Workspace.Map:FindFirstChild("Regions")
    if regions then
        for _, r in ipairs(regions:GetChildren()) do
            local p = getModelPosition(r)
            if p then
                local d = (p - pos).Magnitude
                if d < bestDist then
                    bestDist = d
                    bestName = r.Name
                end
            end
        end
    end
    if bestDist > 1600 then
        return "Open Sea (near " .. bestName .. ")"
    end
    return bestName
end

S._radar = S._radar or {}
S._radar.getIslandName = resolveNearestIslandName
S._radar.lastPos = S._radar.lastPos or {}

local function resolveFruitRarity(name, inst)
    if inst and inst.Parent then
        local r = inst:GetAttribute("Rarity") or inst:GetAttribute("FruitRarity")
        if type(r) == "string" and r ~= "" then return r end
    end
    local tbl = (type(FruitDataMod) == "table" and type(FruitDataMod.Fruits) == "table") and FruitDataMod.Fruits or FruitDataMod
    if type(tbl) == "table" and type(name) == "string" then
        local clean = name:gsub("%s*[Dd]evil%s*[Ff]ruit$", ""):gsub("%s*[Ff]ruit$", ""):match("^%s*(.-)%s*$")
        local entry = tbl[name] or tbl[clean]
        if type(entry) == "table" and type(entry.Rarity) == "string" then
            return entry.Rarity
        end
        for k, v in pairs(tbl) do
            if type(v) == "table" and type(k) == "string" and (k:lower() == name:lower() or k:lower() == clean:lower()) then
                if type(v.Rarity) == "string" then return v.Rarity end
            end
        end
    end
    return "Devil Fruit"
end

local function playFruitChime()
    if not S.fruitNotifier.soundAlert then return end
    pcall(function()
        local sample = nil
        for _, d in ipairs(ReplicatedStorage:GetDescendants()) do
            if d:IsA("Sound") and d.SoundId ~= "" then
                local n = d.Name:lower()
                if n:find("notif") or n:find("chime") or n:find("unlock") or n:find("reward") or n:find("open") then
                    sample = d
                    break
                end
            end
        end
        if sample then
            local s = sample:Clone()
            s.Volume = math.max(0.7, s.Volume)
            s.Parent = SoundService
            s:Play()
            task.delay(3, function() pcall(function() s:Destroy() end) end)
        end
    end)
end

local function destroyFruitBanner()
    bannerActiveRec = nil
    if bannerGui then
        pcall(function() bannerGui:Destroy() end)
        bannerGui = nil
        bannerFrame = nil
        bannerTitle = nil
        bannerSub = nil
    end
end

local function tpToFruitRecord(rec)
    if not rec then return false end
    local pos = (rec.inst and rec.inst.Parent and getModelPosition(rec.inst)) or rec.pos
    if typeof(pos) ~= "Vector3" then return false end
    tpToCFrame(CFrame.new(pos + Vector3.new(0, 5, 0)), true)
    if S.library then
        S.library:Notify("TP -> " .. tostring(rec.name or "Devil Fruit") .. " (" .. tostring(rec.island or "Sea") .. ")", 2.5)
    end
    return true
end

local function grabFruitRecord(rec)
    if not rec then return false end
    local keepGoing = function() return S.live and not S.unloading end
    local prevCF = getHRP() and getHRP().CFrame or nil
    local grabbed = false
    if rec.inst and rec.inst.Parent and rec.source == "WorldFruit" then
        grabbed = stealthUnderCollectFruit(rec.inst, keepGoing)
        releaseUnderHoldSafely(prevCF)
    elseif rec.findId then
        local pos = (rec.inst and rec.inst.Parent and getModelPosition(rec.inst)) or rec.pos
        if typeof(pos) == "Vector3" then
            setUnderHold(CFrame.new(pos - Vector3.new(0, 3.0, 0)))
            task.wait(0.35)
            local pp = rec.inst and rec.inst.Parent and rec.inst:FindFirstChildWhichIsA("ProximityPrompt", true)
            if pp and pp.Enabled and type(fireproximityprompt) == "function" then
                pcall(fireproximityprompt, pp)
            end
            local fe = Remotes:FindFirstChild("FindEvent")
            if fe then
                pcall(function() fe:FireServer("Claim", rec.findId) end)
            end
            task.wait(0.4)
            grabbed = true
            releaseUnderHoldSafely(prevCF)
        end
    else
        grabbed = tpToFruitRecord(rec)
    end
    if grabbed and S.library then
        S.library:Notify("Collected / reached " .. tostring(rec.name or "Devil Fruit"), 2.5)
    end
    return grabbed
end

local function ensureFruitBanner()
    if bannerGui and bannerGui.Parent then return true end
    local ok, gui = pcall(function()
        local g = Instance.new("ScreenGui")
        g.Name = "BeverlyFruitNotifierHud"
        g.ResetOnSpawn = false
        g.IgnoreGuiInset = true
        g.DisplayOrder = 120
        local parentOk = pcall(function() g.Parent = game:GetService("CoreGui") end)
        if not parentOk or not g.Parent then
            g.Parent = LocalPlayer:WaitForChild("PlayerGui")
        end

        local frame = Instance.new("Frame")
        frame.Name = "Banner"
        frame.AnchorPoint = Vector2.new(0.5, 0)
        frame.Position = UDim2.new(0.5, 0, 0, 56)
        frame.Size = UDim2.fromOffset(420, 68)
        frame.BackgroundColor3 = Color3.fromRGB(20, 16, 28)
        frame.BackgroundTransparency = 0.08
        frame.BorderSizePixel = 0
        frame.Visible = false
        frame.Parent = g

        local corner = Instance.new("UICorner")
        corner.CornerRadius = UDim.new(0, 10)
        corner.Parent = frame

        local stroke = Instance.new("UIStroke")
        stroke.Color = Color3.fromRGB(168, 102, 255)
        stroke.Thickness = 1.6
        stroke.Parent = frame

        local accent = Instance.new("Frame")
        accent.Size = UDim2.new(0, 4, 1, -14)
        accent.Position = UDim2.new(0, 7, 0, 7)
        accent.BackgroundColor3 = Color3.fromRGB(186, 122, 255)
        accent.BorderSizePixel = 0
        accent.Parent = frame
        local acCorner = Instance.new("UICorner")
        acCorner.CornerRadius = UDim.new(0, 3)
        acCorner.Parent = accent

        local title = Instance.new("TextLabel")
        title.BackgroundTransparency = 1
        title.Position = UDim2.new(0, 18, 0, 7)
        title.Size = UDim2.new(1, -158, 0, 24)
        title.Font = Enum.Font.GothamBold
        title.TextSize = 14
        title.TextColor3 = Color3.fromRGB(240, 224, 255)
        title.TextXAlignment = Enum.TextXAlignment.Left
        title.TextTruncate = Enum.TextTruncate.AtEnd
        title.Text = "DEVIL FRUIT DETECTED"
        title.Parent = frame

        local sub = Instance.new("TextLabel")
        sub.BackgroundTransparency = 1
        sub.Position = UDim2.new(0, 18, 0, 33)
        sub.Size = UDim2.new(1, -158, 0, 24)
        sub.Font = Enum.Font.GothamMedium
        sub.TextSize = 12
        sub.TextColor3 = Color3.fromRGB(190, 182, 210)
        sub.TextXAlignment = Enum.TextXAlignment.Left
        sub.TextTruncate = Enum.TextTruncate.AtEnd
        sub.Text = "Island | Distance"
        sub.Parent = frame

        local function makeBtn(txt, xOff, w, bgCol, onClick)
            local b = Instance.new("TextButton")
            b.Size = UDim2.fromOffset(w, 30)
            b.Position = UDim2.new(1, xOff, 0.5, -15)
            b.BackgroundColor3 = bgCol
            b.BorderSizePixel = 0
            b.Font = Enum.Font.GothamBold
            b.TextSize = 12
            b.TextColor3 = Color3.fromRGB(255, 255, 255)
            b.Text = txt
            b.AutoButtonColor = true
            b.Parent = frame
            local bc = Instance.new("UICorner")
            bc.CornerRadius = UDim.new(0, 6)
            bc.Parent = b
            b.MouseButton1Click:Connect(function()
                task.spawn(onClick)
            end)
            return b
        end

        makeBtn("TP", -132, 44, Color3.fromRGB(122, 74, 214), function()
            if bannerActiveRec then tpToFruitRecord(bannerActiveRec) end
        end)
        makeBtn("Grab", -82, 48, Color3.fromRGB(52, 146, 94), function()
            if bannerActiveRec then grabFruitRecord(bannerActiveRec) end
        end)
        makeBtn("X", -28, 22, Color3.fromRGB(68, 54, 78), function()
            bannerActiveRec = nil
            if bannerFrame then bannerFrame.Visible = false end
        end)

        bannerFrame = frame
        bannerTitle = title
        bannerSub = sub
        return g
    end)
    if ok and gui then
        bannerGui = gui
        return true
    end
    return false
end

local function showFruitBanner(rec)
    if not S.fruitNotifier.hudBanner then return end
    if not ensureFruitBanner() then return end
    bannerActiveRec = rec
    local hrp = getHRP()
    local pos = (rec.inst and rec.inst.Parent and getModelPosition(rec.inst)) or rec.pos
    local distTxt = (hrp and typeof(pos) == "Vector3") and (math.floor((pos - hrp.Position).Magnitude) .. "m") or "?"
    bannerTitle.Text = string.format("DEVIL FRUIT: %s [%s]", tostring(rec.name or "Devil Fruit"), tostring(rec.rarity or "Fruit"))
    bannerSub.Text = string.format("%s  •  %s  •  %s", tostring(rec.island or "Unknown"), distTxt, tostring(rec.source or "World"))
    bannerFrame.Visible = true
end

local function registerDetectedFruit(key, name, pos, source, inst, findId, explicitIsland)
    if not S.live or S.unloading then return end
    local island = explicitIsland or resolveNearestIslandName(pos)
    local rarity = resolveFruitRarity(name, inst)
    local rec = {
        key = key,
        name = tostring(name or "Devil Fruit"),
        rarity = rarity,
        island = island,
        pos = pos,
        source = source or "WorldFruit",
        inst = inst,
        findId = findId,
        detectedAt = os.clock(),
    }
    S.fruitNotifier.activeFruits[key] = rec

    if notifiedKeys[key] then return end
    notifiedKeys[key] = os.clock()

    if not S.fruitNotifier.enabled then return end

    S.fruitNotifier.detectedCount = S.fruitNotifier.detectedCount + 1
    S.fruitNotifier.lastFruit = rec

    local hrp = getHRP()
    local distTxt = (hrp and typeof(pos) == "Vector3") and (math.floor((pos - hrp.Position).Magnitude) .. "m") or "?"
    S.fruitNotifier.status = string.format("%s @ %s (%s)", rec.name, rec.island, distTxt)

    playFruitChime()
    if S.library then
        S.library:Notify(string.format("[DEVIL FRUIT] %s (%s) on %s (%s)!", rec.name, rec.rarity, rec.island, distTxt), 8)
    end
    showFruitBanner(rec)

    if S.fruitNotifier.webhookAlert and tostring(S.safety.webhookUrl or "") ~= "" then
        sendWebhookNotice(
            "Devil Fruit Spawned!",
            string.format("**%s** (%s)\nIsland: **%s**\nDistance: `%s` | Source: `%s`", rec.name, rec.rarity, rec.island, distTxt, rec.source),
            10181046
        )
    end

    if S.fruitNotifier.autoCollect then
        task.spawn(function()
            grabFruitRecord(rec)
        end)
    end
end

local function clearDetectedFruit(key)
    S.fruitNotifier.activeFruits[key] = nil
    if bannerActiveRec and bannerActiveRec.key == key then
        bannerActiveRec = nil
        if bannerFrame then bannerFrame.Visible = false end
    end
end

-- 1. Watch Workspace.WorldFruits (STRICTLY real Devil Fruits — ignores Grove food fruits like Mango/Orange)
local function attachWorldFruitsWatcher(wf)
    if not wf then return end
    local function handleFruitObj(f)
        if not f or not f.Parent then return end
        task.defer(function()
            task.wait(0.15)
            if not f or not f.Parent or not S.live or S.unloading then return end
            local fname = f:GetAttribute("FruitName") or f:GetAttribute("DisplayName") or f.Name
            if not isRealDevilFruit(fname, f, "WorldFruit") then return end
            local pos = getModelPosition(f)
            local reg = f:GetAttribute("RegionName")
            registerDetectedFruit(f, fname, pos, "WorldFruit", f, nil, type(reg) == "string" and reg ~= "" and reg or nil)
        end)
    end
    for _, f in ipairs(wf:GetChildren()) do
        handleFruitObj(f)
    end
    addConn(wf.ChildAdded:Connect(handleFruitObj))
    addConn(wf.ChildRemoved:Connect(function(f)
        clearDetectedFruit(f)
    end))
end

local existingWF = Workspace:FindFirstChild("WorldFruits")
if existingWF then
    attachWorldFruitsWatcher(existingWF)
else
    addConn(Workspace.ChildAdded:Connect(function(ch)
        if ch.Name == "WorldFruits" then
            attachWorldFruitsWatcher(ch)
        end
    end))
end

-- 2. Watch FindEvent (Kind == "fruit" spawns with global Vector3 Position even across unstreamed islands!)
local findEvRem = Remotes:FindFirstChild("FindEvent")
if findEvRem and findEvRem:IsA("RemoteEvent") then
    local function handleFindItem(item)
        if type(item) ~= "table" or item.Kind ~= "fruit" then return end
        local key = "find:" .. tostring(item.Id)
        local fname = item.FruitName or item.Name or item.DisplayName or "Devil Fruit"
        local pos = typeof(item.Position) == "Vector3" and item.Position or nil
        local findsFolder = Workspace:FindFirstChild("FindsLocal")
        local mdl = findsFolder and findsFolder:FindFirstChild(tostring(item.Id)) or nil
        registerDetectedFruit(key, fname, pos, "Find", mdl, tostring(item.Id), item.Region or item.Island)
    end
    addConn(findEvRem.OnClientEvent:Connect(function(action, payload)
        if not S.live or S.unloading then return end
        if action == "Spawn" then
            handleFindItem(payload)
        elseif action == "Sync" and type(payload) == "table" and type(payload.Items) == "table" then
            for _, item in ipairs(payload.Items) do
                handleFindItem(item)
            end
        elseif (action == "Despawn" or action == "Found") and type(payload) == "string" then
            clearDetectedFruit("find:" .. payload)
        end
    end))
end

-- 3. Watch Workspace.FindsLocal for any Devil Fruit prop
local function attachFindsLocalWatcher(fl)
    if not fl then return end
    local function checkProp(ch)
        task.defer(function()
            task.wait(0.15)
            if not ch or not ch.Parent or not S.live or S.unloading then return end
            local pp = ch:FindFirstChild("FindPrompt", true) or ch:FindFirstChildWhichIsA("ProximityPrompt", true)
            local objTxt = pp and tostring(pp.ObjectText):lower() or ""
            local isFruit = objTxt:find("devil fruit", 1, true) ~= nil
                or ch.Name:lower():sub(1, 6) == "fruit:"
            if isFruit then
                local pos = getModelPosition(ch)
                registerDetectedFruit("findlocal:" .. ch.Name, ch:GetAttribute("FruitName") or "Devil Fruit", pos, "FindsLocal", ch, ch.Name, nil)
            end
        end)
    end
    for _, ch in ipairs(fl:GetChildren()) do checkProp(ch) end
    addConn(fl.ChildAdded:Connect(checkProp))
    addConn(fl.ChildRemoved:Connect(function(ch) clearDetectedFruit("findlocal:" .. ch.Name) end))
end
local existingFL = Workspace:FindFirstChild("FindsLocal")
if existingFL then
    attachFindsLocalWatcher(existingFL)
else
    addConn(Workspace.ChildAdded:Connect(function(ch)
        if ch.Name == "FindsLocal" then attachFindsLocalWatcher(ch) end
    end))
end

-- 4. Watch Server Notification remote for official Devil Fruit Notifier / server-wide fruit broadcasts
local notifRem = Remotes:FindFirstChild("Notification")
if notifRem and notifRem:IsA("RemoteEvent") then
    addConn(notifRem.OnClientEvent:Connect(function(a1, a2)
        if not S.live or S.unloading then return end
        local text = tostring(a1 or "") .. (a2 ~= nil and (" " .. tostring(a2)) or "")
        local low = text:lower()
        if low:find("devil fruit", 1, true) and (low:find("appear", 1, true) or low:find("spawn", 1, true) or low:find("washed", 1, true) or low:find("grew", 1, true) or low:find("island", 1, true)) then
            local matchedIsl, matchedPos = nil, nil
            for _, isl in ipairs(HOP_ISLANDS) do
                if low:find(isl.name:lower(), 1, true) then
                    matchedIsl = isl.name
                    matchedPos = getRegionPosition(isl.name) or isl.pos
                    break
                end
            end
            registerDetectedFruit("srv:" .. text .. ":" .. math.floor(os.clock() / 30), "Devil Fruit", matchedPos, "ServerAlert", nil, nil, matchedIsl or "Check Notification")
        end
    end))
end

-- 5. Periodic banner distance updater & stale fruit cleanup
spawnLoop("DevilFruitNotifier", function()
    local hrp = getHRP()
    local activeCount = 0
    for key, rec in pairs(S.fruitNotifier.activeFruits) do
        if rec.inst and not rec.inst.Parent then
            clearDetectedFruit(key)
        else
            activeCount = activeCount + 1
        end
    end
    if bannerActiveRec and bannerFrame and bannerFrame.Visible then
        if not S.fruitNotifier.hudBanner or not S.fruitNotifier.enabled then
            bannerFrame.Visible = false
        else
            local pos = (bannerActiveRec.inst and bannerActiveRec.inst.Parent and getModelPosition(bannerActiveRec.inst)) or bannerActiveRec.pos
            local distTxt = (hrp and typeof(pos) == "Vector3") and (math.floor((pos - hrp.Position).Magnitude) .. "m") or "?"
            bannerSub.Text = string.format("%s  •  %s  •  %s", tostring(bannerActiveRec.island or "Unknown"), distTxt, tostring(bannerActiveRec.source or "World"))
        end
    end
    if activeCount == 0 and S.fruitNotifier.enabled and not S.fruitNotifier.lastFruit then
        S.fruitNotifier.status = "Watching (0 active)"
    end
    task.wait(0.6)
end)

S._fruitNotifier = {
    isDevilFruit = isRealDevilFruit,
    destroy = destroyFruitBanner,
    tpLast = function()
        if S.fruitNotifier.lastFruit then
            return tpToFruitRecord(S.fruitNotifier.lastFruit)
        end
        return false
    end,
    grabLast = function()
        if S.fruitNotifier.lastFruit then
            return grabFruitRecord(S.fruitNotifier.lastFruit)
        end
        return false
    end,
    testBanner = function()
        local hrp = getHRP()
        local p = hrp and hrp.Position or Vector3.new(6546, 17, 1092)
        local testRec = {
            key = "test:" .. tostring(os.clock()),
            name = "Light Fruit (Test)",
            rarity = "Mythic",
            island = resolveNearestIslandName(p),
            pos = p,
            source = "Preview",
            detectedAt = os.clock(),
        }
        playFruitChime()
        showFruitBanner(testRec)
        if S.library then
            S.library:Notify("[DEVIL FRUIT] Preview alert on " .. testRec.island, 4)
        end
    end,
}
end)()

-- ============================================================================
-- PLAYER RADAR UI (FLOATING DRAGGABLE NEAREST-PLAYER DISTANCE LIST)
-- ============================================================================
S._radar = S._radar or {}
S._radar.lastPos = S._radar.lastPos or {}
do
local RADAR_MAX_POOL = 10
local RADAR_DEFAULT_POS = UDim2.new(1, -246, 0.56, -80)
local radarState = {
    gui = nil,
    panel = nil,
    header = nil,
    divider = nil,
    title = nil,
    dot = nil,
    countLbl = nil,
    emptyLbl = nil,
    stroke = nil,
    rows = {},
    customPos = nil,
}

local function formatRadarDist(studs)
    if studs >= 1000 then
        return string.format("%.1fkm", studs / 1000)
    end
    return string.format("%dm", math.floor(studs + 0.5))
end

local function getRadarColorForDist(studs, isStaff)
    if isStaff then
        return Color3.fromRGB(255, 82, 96)
    elseif studs <= 80 then
        return Color3.fromRGB(255, 102, 102)
    elseif studs <= 220 then
        return Color3.fromRGB(255, 202, 82)
    elseif studs <= 650 then
        return Color3.fromRGB(115, 202, 255)
    end
    return Color3.fromRGB(165, 170, 180)
end

local function refreshRadarTheme()
    if not radarState.panel then return end
    local sc = (S.library and S.library.Scheme) or {}
    local bg = sc.BackgroundColor or Color3.fromRGB(19, 19, 21)
    local surf = sc.SurfaceColor or Color3.fromRGB(25, 25, 28)
    local mainC = sc.MainColor or Color3.fromRGB(32, 32, 36)
    local out = sc.OutlineColor or Color3.fromRGB(54, 54, 58)
    local fontC = sc.FontColor or Color3.fromRGB(228, 228, 232)
    local muted = sc.MutedFontColor or Color3.fromRGB(140, 140, 146)
    local accent = sc.AccentColor or Color3.fromRGB(186, 187, 192)

    radarState.panel.BackgroundColor3 = bg
    radarState.stroke.Color = out
    radarState.divider.BackgroundColor3 = out
    radarState.title.TextColor3 = fontC
    radarState.dot.BackgroundColor3 = accent
    radarState.countLbl.TextColor3 = muted
    radarState.emptyLbl.TextColor3 = muted
    for i, row in ipairs(radarState.rows) do
        row.frame.BackgroundColor3 = (i % 2 == 0) and mainC or surf
        row.nameLbl.TextColor3 = fontC
    end
end

local function destroyRadarUI()
    if radarState.gui then
        pcall(function() radarState.gui:Destroy() end)
    end
    radarState.gui = nil
    radarState.panel = nil
    radarState.header = nil
    radarState.divider = nil
    radarState.title = nil
    radarState.dot = nil
    radarState.countLbl = nil
    radarState.emptyLbl = nil
    radarState.stroke = nil
    table.clear(radarState.rows)
end

local function resetRadarPosition()
    radarState.customPos = RADAR_DEFAULT_POS
    if radarState.panel then
        radarState.panel.Position = RADAR_DEFAULT_POS
    end
end

local function ensureRadarUI()
    if radarState.gui and radarState.gui.Parent then
        return radarState.gui
    end
    destroyRadarUI()

    local parentGui
    if type(gethui) == "function" then
        pcall(function() parentGui = gethui() end)
    end
    if not parentGui then
        pcall(function() parentGui = game:GetService("CoreGui") end)
    end
    if not parentGui then
        parentGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
    end
    if not parentGui then return nil end

    -- Remove stale radar UI from previous loads
    for _, child in ipairs(parentGui:GetChildren()) do
        if child:IsA("ScreenGui") and child.Name == "BeverlyRadarGui" then
            pcall(function() child:Destroy() end)
        end
    end

    local sg = Instance.new("ScreenGui")
    sg.Name = "BeverlyRadarGui"
    sg.ResetOnSpawn = false
    sg.IgnoreGuiInset = true
    sg.DisplayOrder = 15
    sg.Enabled = false
    sg.Parent = parentGui

    local panel = Instance.new("Frame")
    panel.Name = "RadarPanel"
    panel.Size = UDim2.fromOffset(234, 58)
    panel.Position = radarState.customPos or RADAR_DEFAULT_POS
    panel.BackgroundTransparency = 0.14
    panel.BorderSizePixel = 0
    panel.ClipsDescendants = true
    panel.Parent = sg

    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(0, 8)
    corner.Parent = panel

    local stroke = Instance.new("UIStroke")
    stroke.Thickness = 1
    stroke.Transparency = 0.2
    stroke.Parent = panel

    local header = Instance.new("Frame")
    header.Name = "Header"
    header.Size = UDim2.new(1, 0, 0, 26)
    header.BackgroundTransparency = 1
    header.Active = true
    header.Parent = panel

    local dot = Instance.new("Frame")
    dot.Size = UDim2.fromOffset(6, 6)
    dot.Position = UDim2.new(0, 10, 0.5, -3)
    dot.BorderSizePixel = 0
    dot.Parent = header
    local dotCorner = Instance.new("UICorner")
    dotCorner.CornerRadius = UDim.new(1, 0)
    dotCorner.Parent = dot

    local title = Instance.new("TextLabel")
    title.Size = UDim2.new(1, -92, 1, 0)
    title.Position = UDim2.fromOffset(22, 0)
    title.BackgroundTransparency = 1
    title.Font = Enum.Font.GothamBold
    title.TextSize = 11
    title.TextXAlignment = Enum.TextXAlignment.Left
    title.Text = "PLAYER RADAR"
    title.Parent = header

    local countLbl = Instance.new("TextLabel")
    countLbl.Size = UDim2.fromOffset(66, 26)
    countLbl.Position = UDim2.new(1, -74, 0, 0)
    countLbl.BackgroundTransparency = 1
    countLbl.Font = Enum.Font.GothamMedium
    countLbl.TextSize = 10
    countLbl.TextXAlignment = Enum.TextXAlignment.Right
    countLbl.Text = "0 near"
    countLbl.Parent = header

    local divider = Instance.new("Frame")
    divider.Size = UDim2.new(1, -16, 0, 1)
    divider.Position = UDim2.fromOffset(8, 26)
    divider.BorderSizePixel = 0
    divider.BackgroundTransparency = 0.35
    divider.Parent = panel

    local emptyLbl = Instance.new("TextLabel")
    emptyLbl.Size = UDim2.new(1, -16, 0, 22)
    emptyLbl.Position = UDim2.fromOffset(8, 31)
    emptyLbl.BackgroundTransparency = 1
    emptyLbl.Font = Enum.Font.Gotham
    emptyLbl.TextSize = 11
    emptyLbl.Text = "No players in range"
    emptyLbl.Visible = true
    emptyLbl.Parent = panel

    -- Smooth dragging via Header bar
    local dragging = false
    local dragStart, startPos
    header.InputBegan:Connect(function(inp)
        if inp.UserInputType == Enum.UserInputType.MouseButton1 or inp.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            dragStart = inp.Position
            startPos = panel.Position
        end
    end)
    addConn(UserInputService.InputChanged:Connect(function(inp)
        if dragging and (inp.UserInputType == Enum.UserInputType.MouseMovement or inp.UserInputType == Enum.UserInputType.Touch) then
            local delta = inp.Position - dragStart
            local newPos = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
            panel.Position = newPos
            radarState.customPos = newPos
        end
    end))
    addConn(UserInputService.InputEnded:Connect(function(inp)
        if inp.UserInputType == Enum.UserInputType.MouseButton1 or inp.UserInputType == Enum.UserInputType.Touch then
            dragging = false
        end
    end))

    radarState.gui = sg
    radarState.panel = panel
    radarState.header = header
    radarState.divider = divider
    radarState.title = title
    radarState.dot = dot
    radarState.countLbl = countLbl
    radarState.emptyLbl = emptyLbl
    radarState.stroke = stroke

    for i = 1, RADAR_MAX_POOL do
        local rowF = Instance.new("Frame")
        rowF.Name = "Row" .. i
        rowF.Size = UDim2.new(1, -12, 0, 20)
        rowF.Position = UDim2.fromOffset(6, 31 + (i - 1) * 22)
        rowF.BackgroundTransparency = 0.25
        rowF.BorderSizePixel = 0
        rowF.Visible = false
        rowF.Parent = panel

        local rc = Instance.new("UICorner")
        rc.CornerRadius = UDim.new(0, 4)
        rc.Parent = rowF

        local bar = Instance.new("Frame")
        bar.Size = UDim2.fromOffset(3, 12)
        bar.Position = UDim2.new(0, 4, 0.5, -6)
        bar.BorderSizePixel = 0
        bar.Parent = rowF
        local bc = Instance.new("UICorner")
        bc.CornerRadius = UDim.new(1, 0)
        bc.Parent = bar

        local nameLbl = Instance.new("TextLabel")
        nameLbl.Size = UDim2.new(1, -76, 1, 0)
        nameLbl.Position = UDim2.fromOffset(12, 0)
        nameLbl.BackgroundTransparency = 1
        nameLbl.Font = Enum.Font.GothamMedium
        nameLbl.TextSize = 11
        nameLbl.TextXAlignment = Enum.TextXAlignment.Left
        nameLbl.TextTruncate = Enum.TextTruncate.AtEnd
        nameLbl.Parent = rowF

        local distLbl = Instance.new("TextLabel")
        distLbl.Size = UDim2.fromOffset(58, 20)
        distLbl.Position = UDim2.new(1, -63, 0, 0)
        distLbl.BackgroundTransparency = 1
        distLbl.Font = Enum.Font.GothamBold
        distLbl.TextSize = 11
        distLbl.TextXAlignment = Enum.TextXAlignment.Right
        distLbl.Parent = rowF

        radarState.rows[i] = {
            frame = rowF,
            bar = bar,
            nameLbl = nameLbl,
            distLbl = distLbl,
        }
    end

    refreshRadarTheme()
    return sg
end

local function updateRadarUI()
    if not S.esp.playerRadar or not S.live or S.unloading then
        if radarState.gui then
            radarState.gui.Enabled = false
        end
        return
    end

    local sg = ensureRadarUI()
    if not sg then return end
    sg.Enabled = true

    local myPos = getModelPosition(getChar())
    if not myPos then
        local cam = Workspace.CurrentCamera
        myPos = cam and cam.CFrame.Position
    end
    if not myPos then return end

    local maxRange = tonumber(S.esp.radarMaxRange) or 15000
    local maxRows = math.clamp(math.floor(tonumber(S.esp.radarMaxRows) or 5), 1, RADAR_MAX_POOL)
    local liveOnly = S.esp.radarLiveOnly == true
    local myLv = tonumber(LocalPlayer:GetAttribute("Level")) or 0
    local list = {}

    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LocalPlayer and plr.Character then
            local ch = plr.Character
            local livePart = ch:FindFirstChild("HumanoidRootPart")
                or ch:FindFirstChild("Head")
                or ch:FindFirstChild("UpperTorso")
                or ch:FindFirstChild("Torso")
            local isLive = livePart ~= nil and livePart:IsA("BasePart")
            if isLive or not liveOnly then
                local pos = nil
                if isLive then
                    pos = livePart.Position
                    S._radar.lastPos[plr.UserId] = pos
                else
                    -- Under StreamingEnabled, far players keep plr.Character with Parent == nil;
                    -- Character:GetPivot().Position still reflects their last known world/island coordinate.
                    local okP, piv = pcall(function() return ch:GetPivot().Position end)
                    local inMenu = okP and typeof(piv) == "Vector3"
                        and (math.abs(piv.X) >= 45000 or math.abs(piv.Y) >= 45000 or math.abs(piv.Z) >= 45000)
                    if not inMenu then
                        if okP and typeof(piv) == "Vector3" and piv.Magnitude > 2 then
                            pos = piv
                        elseif S._radar.lastPos[plr.UserId] then
                            pos = S._radar.lastPos[plr.UserId]
                        end
                    end
                end
                if pos and (isLive or pos.Magnitude > 2) then
                    local delta = pos - myPos
                    local dist = delta.Magnitude
                    if dist <= maxRange then
                        local lvl = tonumber(plr:GetAttribute("Level") or ch:GetAttribute("Level"))
                        local hum = ch:FindFirstChildOfClass("Humanoid")
                        local isKO = (hum and hum.Health <= 0) or ch:GetAttribute("ServerState") == "Unconscious"
                        local isStaff = S.safety.alertedStaff[plr.UserId] == true
                        local isPeer = lvl and myLv > 0 and lvl >= (myLv - 8)
                        local islandName = nil
                        if not isLive and S._radar.getIslandName then
                            local isl = S._radar.getIslandName(pos)
                            if isl and isl ~= "" and isl ~= "Unknown Sea" then
                                islandName = isl:gsub("^Open Sea %(near (.-)%)$", "Sea/%1")
                            end
                        end
                        table.insert(list, {
                            name = plr.Name,
                            lvl = lvl,
                            dist = dist,
                            dy = delta.Y,
                            isKO = isKO,
                            isStaff = isStaff,
                            isLive = isLive,
                            isPeer = isPeer,
                            island = islandName,
                        })
                    end
                end
            end
        end
    end

    table.sort(list, function(a, b)
        if a.isLive ~= b.isLive then
            return a.isLive
        end
        return a.dist < b.dist
    end)

    local liveCount = 0
    for _, it in ipairs(list) do
        if it.isLive then liveCount = liveCount + 1 end
    end
    local shown = math.min(#list, maxRows)
    radarState.countLbl.Text = string.format("%d live / %d", liveCount, #list)
    radarState.emptyLbl.Visible = (shown == 0)

    for i = 1, RADAR_MAX_POOL do
        local row = radarState.rows[i]
        local item = (i <= shown) and list[i] or nil
        if item then
            local col = item.isLive
                and (item.isPeer and not item.isStaff and Color3.fromRGB(255, 208, 72) or getRadarColorForDist(item.dist, item.isStaff))
                or Color3.fromRGB(115, 120, 130)
            row.frame.Visible = true
            row.bar.BackgroundColor3 = col
            local tag = ""
            if item.isStaff then
                tag = "[STAFF] "
            elseif not item.isLive then
                tag = "[?] "
            elseif item.isKO then
                tag = "[KO] "
            end
            local lvTxt = item.lvl and string.format(" (Lv.%d)", item.lvl) or ""
            row.nameLbl.Text = tag .. item.name .. lvTxt
            row.nameLbl.TextColor3 = item.isStaff and Color3.fromRGB(255, 110, 120)
                or (not item.isLive and Color3.fromRGB(135, 140, 150)
                or (item.isPeer and Color3.fromRGB(255, 224, 120)
                or ((S.library and S.library.Scheme and S.library.Scheme.FontColor) or Color3.fromRGB(228, 228, 232))))
            local elev = (item.dy >= 28 and "↑") or (item.dy <= -28 and "↓") or ""
            row.distLbl.Text = (item.isLive and "" or "~") .. formatRadarDist(item.dist) .. elev
            row.distLbl.TextColor3 = col
        else
            row.frame.Visible = false
        end
    end

    radarState.panel.Size = UDim2.fromOffset(234, 31 + math.max(1, shown) * 22 + 5)
end

addConn(Players.PlayerRemoving:Connect(function(plr)
    if S._radar and S._radar.lastPos then
        S._radar.lastPos[plr.UserId] = nil
    end
end))

spawnLoop("PlayerRadar", function()
    if S.esp.playerRadar then
        updateRadarUI()
        task.wait(0.1)
    else
        if radarState.gui and radarState.gui.Enabled then
            radarState.gui.Enabled = false
        end
        task.wait(0.3)
    end
end)

S._radar.refreshTheme = refreshRadarTheme
S._radar.destroy = destroyRadarUI
S._radar.resetPos = resetRadarPosition
S._radar.update = updateRadarUI
S._radar.state = radarState
end

-- ============================================================================
-- HAKI TRIAL & COOLDOWN HUD (FLOATING DRAGGABLE MINI-UI)
-- ============================================================================
S._hakiHud = {}
do
local HAKI_HUD_DEFAULT_POS = UDim2.new(1, -246, 0.34, -40)
local hakiHudState = {
    gui = nil,
    panel = nil,
    header = nil,
    divider = nil,
    title = nil,
    dot = nil,
    badgeLbl = nil,
    stroke = nil,
    trialRow = nil,
    trialLeft = nil,
    trialRight = nil,
    rows = {},
    hintLbl = nil,
    customPos = nil,
}
local cachedClientDataHolder = nil
local lastHakiSnapScanAt = 0

local function getLiveHakiSnapshot()
    if cachedClientDataHolder
        and type(cachedClientDataHolder.ServerData) == "table"
        and type(cachedClientDataHolder.ServerData.HakiUnlockProgression) == "table"
    then
        return cachedClientDataHolder.ServerData.HakiUnlockProgression
    end

    local now = os.clock()
    if (now - lastHakiSnapScanAt) < 2.0 then
        return nil
    end
    lastHakiSnapScanAt = now

    if type(getgc) == "function" then
        local fallback, fallbackUnix = nil, -1
        for _, v in ipairs(getgc(true)) do
            if type(v) == "table" then
                local sd = rawget(v, "ServerData")
                if type(sd) == "table" and type(rawget(sd, "HakiUnlockProgression")) == "table" then
                    cachedClientDataHolder = v
                    return sd.HakiUnlockProgression
                end
                if rawget(v, "Advancement") and rawget(v, "Training") then
                    local su = tonumber(rawget(v, "ServerUnixTime")) or 0
                    if su >= fallbackUnix then
                        fallbackUnix = su
                        fallback = v
                    end
                end
            end
        end
        return fallback
    end
    return nil
end

local function formatHudCd(sec)
    sec = math.max(0, math.floor(tonumber(sec) or 0))
    local m = math.floor(sec / 60)
    local s = sec % 60
    return string.format("%02d:%02d", m, s)
end

local function getHudCooldownRemaining(entry)
    if type(entry) ~= "table" then return 0 end
    local untilT = tonumber(entry.CooldownUntil) or 0
    if untilT > 0 then
        local ok, srvNow = pcall(function() return Workspace:GetServerTimeNow() end)
        if ok and type(srvNow) == "number" then
            return math.max(0, math.floor(untilT - srvNow))
        end
    end
    return math.max(0, math.floor(tonumber(entry.CooldownRemaining) or 0))
end

local function refreshHakiHudTheme()
    if not hakiHudState.panel then return end
    local sc = (S.library and S.library.Scheme) or {}
    local bg = sc.BackgroundColor or Color3.fromRGB(19, 19, 21)
    local surf = sc.SurfaceColor or Color3.fromRGB(25, 25, 28)
    local mainC = sc.MainColor or Color3.fromRGB(32, 32, 36)
    local out = sc.OutlineColor or Color3.fromRGB(54, 54, 58)
    local fontC = sc.FontColor or Color3.fromRGB(228, 228, 232)
    local muted = sc.MutedFontColor or Color3.fromRGB(140, 140, 146)
    local accent = sc.AccentColor or Color3.fromRGB(186, 187, 192)

    hakiHudState.panel.BackgroundColor3 = bg
    hakiHudState.stroke.Color = out
    hakiHudState.divider.BackgroundColor3 = out
    hakiHudState.title.TextColor3 = fontC
    hakiHudState.dot.BackgroundColor3 = accent
    hakiHudState.hintLbl.TextColor3 = muted
    for i, row in ipairs(hakiHudState.rows) do
        row.frame.BackgroundColor3 = (i % 2 == 0) and mainC or surf
        row.leftLbl.TextColor3 = fontC
    end
end

local function destroyHakiHudUI()
    if hakiHudState.gui then
        pcall(function() hakiHudState.gui:Destroy() end)
    end
    hakiHudState.gui = nil
    hakiHudState.panel = nil
    hakiHudState.header = nil
    hakiHudState.divider = nil
    hakiHudState.title = nil
    hakiHudState.dot = nil
    hakiHudState.badgeLbl = nil
    hakiHudState.stroke = nil
    hakiHudState.trialRow = nil
    hakiHudState.trialLeft = nil
    hakiHudState.trialRight = nil
    hakiHudState.hintLbl = nil
    table.clear(hakiHudState.rows)
end

local function resetHakiHudPosition()
    hakiHudState.customPos = HAKI_HUD_DEFAULT_POS
    if hakiHudState.panel then
        hakiHudState.panel.Position = HAKI_HUD_DEFAULT_POS
    end
end

local function ensureHakiHudUI()
    if hakiHudState.gui and hakiHudState.gui.Parent then
        return hakiHudState.gui
    end
    destroyHakiHudUI()

    local parentGui
    if type(gethui) == "function" then
        pcall(function() parentGui = gethui() end)
    end
    if not parentGui then
        pcall(function() parentGui = game:GetService("CoreGui") end)
    end
    if not parentGui then
        parentGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
    end
    if not parentGui then return nil end

    for _, child in ipairs(parentGui:GetChildren()) do
        if child:IsA("ScreenGui") and child.Name == "BeverlyHakiHudGui" then
            pcall(function() child:Destroy() end)
        end
    end

    local sg = Instance.new("ScreenGui")
    sg.Name = "BeverlyHakiHudGui"
    sg.ResetOnSpawn = false
    sg.IgnoreGuiInset = true
    sg.DisplayOrder = 15
    sg.Enabled = false
    sg.Parent = parentGui

    local panel = Instance.new("Frame")
    panel.Name = "HakiHudPanel"
    panel.Size = UDim2.fromOffset(234, 118)
    panel.Position = hakiHudState.customPos or HAKI_HUD_DEFAULT_POS
    panel.BackgroundTransparency = 0.08
    panel.BorderSizePixel = 0
    panel.ClipsDescendants = true
    panel.Parent = sg

    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(0, 8)
    corner.Parent = panel

    local stroke = Instance.new("UIStroke")
    stroke.Thickness = 1
    stroke.Transparency = 0.2
    stroke.Parent = panel

    local header = Instance.new("Frame")
    header.Name = "Header"
    header.Size = UDim2.new(1, 0, 0, 26)
    header.BackgroundTransparency = 1
    header.Active = true
    header.Parent = panel

    local dot = Instance.new("Frame")
    dot.Size = UDim2.fromOffset(6, 6)
    dot.Position = UDim2.new(0, 10, 0.5, -3)
    dot.BorderSizePixel = 0
    dot.Parent = header
    local dotCorner = Instance.new("UICorner")
    dotCorner.CornerRadius = UDim.new(1, 0)
    dotCorner.Parent = dot

    local title = Instance.new("TextLabel")
    title.Size = UDim2.new(1, -96, 1, 0)
    title.Position = UDim2.fromOffset(22, 0)
    title.BackgroundTransparency = 1
    title.Font = Enum.Font.GothamBold
    title.TextSize = 11
    title.TextXAlignment = Enum.TextXAlignment.Left
    title.Text = "HAKI TRIAL HUD"
    title.Parent = header

    local badgeLbl = Instance.new("TextLabel")
    badgeLbl.Size = UDim2.fromOffset(72, 26)
    badgeLbl.Position = UDim2.new(1, -80, 0, 0)
    badgeLbl.BackgroundTransparency = 1
    badgeLbl.Font = Enum.Font.GothamBold
    badgeLbl.TextSize = 10
    badgeLbl.TextXAlignment = Enum.TextXAlignment.Right
    badgeLbl.Text = "STANDBY"
    badgeLbl.Parent = header

    local divider = Instance.new("Frame")
    divider.Size = UDim2.new(1, -16, 0, 1)
    divider.Position = UDim2.fromOffset(8, 26)
    divider.BorderSizePixel = 0
    divider.BackgroundTransparency = 0.35
    divider.Parent = panel

    -- Active trial highlight row
    local trialRow = Instance.new("Frame")
    trialRow.Size = UDim2.new(1, -12, 0, 20)
    trialRow.Position = UDim2.fromOffset(6, 31)
    trialRow.BackgroundColor3 = Color3.fromRGB(68, 46, 22)
    trialRow.BackgroundTransparency = 0.15
    trialRow.BorderSizePixel = 0
    trialRow.Visible = false
    trialRow.Parent = panel
    local trc = Instance.new("UICorner")
    trc.CornerRadius = UDim.new(0, 4)
    trc.Parent = trialRow

    local trialLeft = Instance.new("TextLabel")
    trialLeft.Size = UDim2.new(0.55, 0, 1, 0)
    trialLeft.Position = UDim2.fromOffset(7, 0)
    trialLeft.BackgroundTransparency = 1
    trialLeft.Font = Enum.Font.GothamBold
    trialLeft.TextSize = 11
    trialLeft.TextXAlignment = Enum.TextXAlignment.Left
    trialLeft.TextColor3 = Color3.fromRGB(255, 214, 102)
    trialLeft.Parent = trialRow

    local trialRight = Instance.new("TextLabel")
    trialRight.Size = UDim2.new(0.45, -7, 1, 0)
    trialRight.Position = UDim2.new(0.55, 0, 0, 0)
    trialRight.BackgroundTransparency = 1
    trialRight.Font = Enum.Font.GothamBold
    trialRight.TextSize = 11
    trialRight.TextXAlignment = Enum.TextXAlignment.Right
    trialRight.TextColor3 = Color3.fromRGB(255, 238, 175)
    trialRight.Parent = trialRow

    local dragging = false
    local dragStart, startPos
    header.InputBegan:Connect(function(inp)
        if inp.UserInputType == Enum.UserInputType.MouseButton1 or inp.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            dragStart = inp.Position
            startPos = panel.Position
        end
    end)
    addConn(UserInputService.InputChanged:Connect(function(inp)
        if dragging and (inp.UserInputType == Enum.UserInputType.MouseMovement or inp.UserInputType == Enum.UserInputType.Touch) then
            local delta = inp.Position - dragStart
            local newPos = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
            panel.Position = newPos
            hakiHudState.customPos = newPos
        end
    end))
    addConn(UserInputService.InputEnded:Connect(function(inp)
        if inp.UserInputType == Enum.UserInputType.MouseButton1 or inp.UserInputType == Enum.UserInputType.Touch then
            dragging = false
        end
    end))

    hakiHudState.gui = sg
    hakiHudState.panel = panel
    hakiHudState.header = header
    hakiHudState.divider = divider
    hakiHudState.title = title
    hakiHudState.dot = dot
    hakiHudState.badgeLbl = badgeLbl
    hakiHudState.stroke = stroke
    hakiHudState.trialRow = trialRow
    hakiHudState.trialLeft = trialLeft
    hakiHudState.trialRight = trialRight

    for i = 1, 3 do
        local rowF = Instance.new("Frame")
        rowF.Name = "HakiRow" .. i
        rowF.Size = UDim2.new(1, -12, 0, 20)
        rowF.Position = UDim2.fromOffset(6, 31 + (i - 1) * 22)
        rowF.BackgroundTransparency = 0.25
        rowF.BorderSizePixel = 0
        rowF.Parent = panel

        local rc = Instance.new("UICorner")
        rc.CornerRadius = UDim.new(0, 4)
        rc.Parent = rowF

        local bar = Instance.new("Frame")
        bar.Size = UDim2.fromOffset(3, 12)
        bar.Position = UDim2.new(0, 4, 0.5, -6)
        bar.BorderSizePixel = 0
        bar.Parent = rowF
        local bc = Instance.new("UICorner")
        bc.CornerRadius = UDim.new(1, 0)
        bc.Parent = bar

        local leftLbl = Instance.new("TextLabel")
        leftLbl.Size = UDim2.new(1, -86, 1, 0)
        leftLbl.Position = UDim2.fromOffset(12, 0)
        leftLbl.BackgroundTransparency = 1
        leftLbl.Font = Enum.Font.GothamMedium
        leftLbl.TextSize = 11
        leftLbl.TextXAlignment = Enum.TextXAlignment.Left
        leftLbl.TextTruncate = Enum.TextTruncate.AtEnd
        leftLbl.Parent = rowF

        local rightLbl = Instance.new("TextLabel")
        rightLbl.Size = UDim2.fromOffset(70, 20)
        rightLbl.Position = UDim2.new(1, -75, 0, 0)
        rightLbl.BackgroundTransparency = 1
        rightLbl.Font = Enum.Font.GothamBold
        rightLbl.TextSize = 11
        rightLbl.TextXAlignment = Enum.TextXAlignment.Right
        rightLbl.Parent = rowF

        hakiHudState.rows[i] = {
            frame = rowF,
            bar = bar,
            leftLbl = leftLbl,
            rightLbl = rightLbl,
        }
    end

    local hintLbl = Instance.new("TextLabel")
    hintLbl.Size = UDim2.new(1, -16, 0, 16)
    hintLbl.Position = UDim2.fromOffset(8, 98)
    hintLbl.BackgroundTransparency = 1
    hintLbl.Font = Enum.Font.Gotham
    hintLbl.TextSize = 10
    hintLbl.TextXAlignment = Enum.TextXAlignment.Left
    hintLbl.TextTruncate = Enum.TextTruncate.AtEnd
    hintLbl.Text = "Buso: H + M1->M2 | Obs: G (Spot Dodge)"
    hintLbl.Parent = panel
    hakiHudState.hintLbl = hintLbl

    refreshHakiHudTheme()
    return sg
end

local function formatAdvRow(label, entry)
    if type(entry) ~= "table" then
        return label, "-", Color3.fromRGB(165, 170, 180)
    end
    local clears = tonumber(entry.Clears) or 0
    local stages = tonumber(entry.StageCount) or 3
    local expInto = math.floor(tonumber(entry.ExperienceIntoStage) or 0)
    local expStage = math.max(1, math.floor(tonumber(entry.ExperiencePerStage) or 150))
    if entry.Unlocked == true then
        return string.format("%s (%d/%d)", label, clears, stages), "UNLOCKED", Color3.fromRGB(110, 235, 145)
    end
    local cd = getHudCooldownRemaining(entry)
    local leftTxt = string.format("%s %d/%d (%d/%d)", label, clears, stages, expInto, expStage)
    if cd > 0 then
        return leftTxt, "CD " .. formatHudCd(cd), Color3.fromRGB(255, 118, 98)
    elseif entry.Armed == true then
        return leftTxt, "ARMED!", Color3.fromRGB(255, 214, 92)
    elseif expInto >= expStage then
        return leftTxt, "READY", Color3.fromRGB(115, 215, 255)
    end
    return leftTxt, string.format("%d%%", math.floor((expInto / expStage) * 100)), Color3.fromRGB(165, 170, 180)
end

local function updateHakiHudUI()
    if not S.haki.trialHud or not S.live or S.unloading then
        if hakiHudState.gui then
            hakiHudState.gui.Enabled = false
        end
        return
    end
    local sg = ensureHakiHudUI()
    if not sg then return end
    sg.Enabled = true

    local snap = getLiveHakiSnapshot()
    local adv = snap and snap.Advancement
    local active = snap and snap.ActiveTrial
    local hasActive = type(active) == "table" and type(active.HakiType) == "string"

    local yOff = 31
    if hasActive then
        hakiHudState.trialRow.Visible = true
        hakiHudState.trialRow.Position = UDim2.fromOffset(6, yOff)
        local succ = math.floor(tonumber(active.Successes) or 0)
        local req = math.max(1, math.floor(tonumber(active.RequiredSuccesses) or 5))
        local dmg = math.floor(tonumber(active.DamageTaken) or 0)
        local allow = math.max(1, math.floor(tonumber(active.DamageAllowance) or 1))
        local rem = 0
        if tonumber(active.EndsAt) then
            local ok, srvNow = pcall(function() return Workspace:GetServerTimeNow() end)
            if ok and type(srvNow) == "number" then
                rem = math.max(0, math.floor(tonumber(active.EndsAt) - srvNow))
            end
        end
        hakiHudState.trialLeft.Text = string.format("TRIAL: %s %d/%d", tostring(active.HakiType), succ, req)
        hakiHudState.trialRight.Text = string.format("Hit %d/%d | %ds", dmg, allow, rem)
        hakiHudState.badgeLbl.Text = "IN TRIAL"
        hakiHudState.badgeLbl.TextColor3 = Color3.fromRGB(255, 214, 92)
        if active.HakiType == "Observation" then
            hakiHudState.hintLbl.Text = "Do: Spot Dodge (G) or Future Sight!"
        elseif active.HakiType == "Armament" then
            hakiHudState.hintLbl.Text = "Do: Harden (H) + M1 -> M2 (Emission)"
        else
            hakiHudState.hintLbl.Text = "Do: Conqueror (K) on foes!"
        end
        yOff = yOff + 22
    else
        hakiHudState.trialRow.Visible = false
        hakiHudState.hintLbl.Text = "Buso: H + M1->M2 | Obs: G (Spot Dodge)"
    end

    local armL, armR, armC = formatAdvRow("Buso", adv and adv.Armament)
    local obsL, obsR, obsC = formatAdvRow("Obs", adv and adv.Observation)
    local awkConq = snap and snap.Awakening and snap.Awakening.Conqueror
    local advConq = adv and adv.Conqueror
    local wpData = snap and snap.Willpower
    local conqL, conqR, conqC
    if type(awkConq) == "table" and awkConq.Unlocked ~= true then
        if awkConq.Open == true then
            local frac = math.clamp(tonumber(awkConq.Fraction) or 0, 0, 1)
            local xp = math.floor(frac * 300 + 0.5)
            local pct = math.floor(frac * 100 + 0.5)
            local cd = getHudCooldownRemaining(awkConq)
            conqL = string.format("Conq Awk (%d/300)", xp)
            if cd > 0 then
                conqR, conqC = "CD " .. formatHudCd(cd), Color3.fromRGB(255, 118, 98)
            elseif awkConq.Ready == true or awkConq.Full == true then
                conqR, conqC = "ERUPT!", Color3.fromRGB(255, 214, 92)
            elseif frac >= 0.5 then
                conqR, conqC = string.format("%d%% LIVE", pct), Color3.fromRGB(255, 165, 255)
            else
                conqR, conqC = string.format("%d%%", pct), Color3.fromRGB(198, 162, 255)
            end
        else
            conqL, conqR, conqC = "Conq Awk", "NEED ADV", Color3.fromRGB(145, 150, 160)
        end
    elseif type(advConq) == "table" then
        if advConq.Unlocked == true and type(wpData) == "table" then
            conqL = string.format("Conq (WP Lv.%d)", math.floor(tonumber(wpData.Level) or 0))
            conqR, conqC = "UNLOCKED", Color3.fromRGB(110, 235, 145)
        else
            conqL, conqR, conqC = formatAdvRow("Adv Conq", advConq)
        end
    else
        conqL, conqR, conqC = "Conqueror", "LOCKED", Color3.fromRGB(145, 150, 160)
    end

    if not hasActive then
        local armDone = adv and adv.Armament and adv.Armament.Unlocked == true
        local obsDone = adv and adv.Observation and adv.Observation.Unlocked == true
        if armDone and obsDone and type(awkConq) == "table" and awkConq.Open == true and awkConq.Unlocked ~= true then
            hakiHudState.hintLbl.Text = "Conq XP: Boss+15 | KO+15 | Grip+10 (K)"
        elseif armDone and obsDone and type(advConq) == "table" and advConq.Unlocked ~= true then
            hakiHudState.hintLbl.Text = "Adv Conq: Spirit Domination (K) +10/hit"
        end
    end

    local entries = {
        { armL, armR, armC },
        { obsL, obsR, obsC },
        { conqL, conqR, conqC },
    }
    for i = 1, 3 do
        local row = hakiHudState.rows[i]
        row.frame.Position = UDim2.fromOffset(6, yOff + (i - 1) * 22)
        row.leftLbl.Text = entries[i][1]
        row.rightLbl.Text = entries[i][2]
        row.rightLbl.TextColor3 = entries[i][3]
        row.bar.BackgroundColor3 = entries[i][3]
    end

    if not hasActive then
        local armCd = adv and adv.Armament and getHudCooldownRemaining(adv.Armament) or 0
        local obsCd = adv and adv.Observation and getHudCooldownRemaining(adv.Observation) or 0
        local conqCd = (advConq and getHudCooldownRemaining(advConq) or 0) + (awkConq and getHudCooldownRemaining(awkConq) or 0)
        if (adv and adv.Armament and adv.Armament.Armed and armCd == 0)
            or (adv and adv.Observation and adv.Observation.Armed and obsCd == 0)
            or (advConq and advConq.Armed and conqCd == 0)
            or (awkConq and awkConq.Open and not awkConq.Unlocked and (awkConq.Ready or awkConq.Full) and conqCd == 0) then
            hakiHudState.badgeLbl.Text = "READY"
            hakiHudState.badgeLbl.TextColor3 = Color3.fromRGB(255, 214, 92)
        elseif armCd > 0 or obsCd > 0 or conqCd > 0 then
            hakiHudState.badgeLbl.Text = "COOLDOWN"
            hakiHudState.badgeLbl.TextColor3 = Color3.fromRGB(255, 118, 98)
        elseif awkConq and awkConq.Open and not awkConq.Unlocked then
            hakiHudState.badgeLbl.Text = "CONQ AWK"
            hakiHudState.badgeLbl.TextColor3 = Color3.fromRGB(198, 162, 255)
        else
            hakiHudState.badgeLbl.Text = "GRIND"
            hakiHudState.badgeLbl.TextColor3 = Color3.fromRGB(165, 170, 180)
        end
    end

    local hintY = yOff + 67
    hakiHudState.hintLbl.Position = UDim2.fromOffset(8, hintY)
    hakiHudState.panel.Size = UDim2.fromOffset(234, hintY + 18)
end

spawnLoop("HakiTrialHud", function()
    if S.haki.trialHud then
        updateHakiHudUI()
        task.wait(0.4)
    else
        if hakiHudState.gui and hakiHudState.gui.Enabled then
            hakiHudState.gui.Enabled = false
        end
        task.wait(0.45)
    end
end)

S._hakiHud.refreshTheme = refreshHakiHudTheme
S._hakiHud.destroy = destroyHakiHudUI
S._hakiHud.resetPos = resetHakiHudPosition
S._hakiHud.update = updateHakiHudUI
S._hakiHud.getSnapshot = getLiveHakiSnapshot
end

-- ============================================================================
-- UNLOAD HANDLER
-- ============================================================================
function API.Unload()
    if S.unloading then return end
    S.unloading = true
    S.live = false
    S.farm.enabled = false
    S.farm.autoBoss = false
    S.farm.instaKill = false
    S.farm.viewNetOwner = false
    if S._instaKill and S._instaKill.clearHighlights then pcall(S._instaKill.clearHighlights) end
    S.story.enabled = false
    if S._story and S._story.reset then S._story.reset(false) end
    S.mission.enabled = false
    S.outpost.enabled = false
    S.ship.enabled = false
    S.islandBoss.enabled = false
    if S._ship and S._ship.resetHelm then S._ship.resetHelm() end
    S.fish.enabled = false
    S.haki.autoObsTrial = false
    S.haki.autoConqFarm = false
    if S._conqFarm and S._conqFarm.stop then pcall(S._conqFarm.stop) end
    S.haki.autoEmission = false
    S.world.autoHopLoot = false
    S.world.dealerScanning = false
    S.quest.autoQuest = false
    S.movement.flyEnabled = false
    S.movement.walkSpeedEnabled = false
    S.movement.jumpHeightEnabled = false
    S.movement.noclip = false
    S.movement.instantPrompts = false
    pcall(restoreCollisions)
    do
        local c = getChar()
        local h = getHum(c)
        if c and h then
            h.WalkSpeed = tonumber(c:GetAttribute("BaseWalkSpeed")) or 16
            h.JumpHeight = tonumber(c:GetAttribute("BaseJumpHeight")) or 7.2
        end
    end
    pcall(refreshAllPrompts)
    pcall(setFullBrightState, false)
    pcall(S._radar.destroy)
    S.esp.playerRadar = false
    pcall(S._hakiHud.destroy)
    S.haki.trialHud = false
    if S._fruitNotifier and S._fruitNotifier.destroy then pcall(S._fruitNotifier.destroy) end
    S.farm.healingNow = false
    releaseUnderHoldSafely(outpostSavedReturnCF or hopSavedReturnCF)
    outpostSavedReturnCF = nil
    hopSavedReturnCF = nil
    cancelMove()
    cleanupFly()
    clearESP()

    -- Restore QTE hooks
    for QTE, orig in pairs(S.hookedQTE) do
        if type(QTE) == "table" then
            pcall(function()
                if orig.indicator then QTE.indicator = orig.indicator end
                if orig.new then QTE.new = orig.new end
            end)
        end
        S.hookedQTE[QTE] = nil
    end

    -- Clear 3D Attack Hitbox Visualizer & Floating Parry Log HUD & Release Stuck Block
    if S._parryEngine then
        if S._parryEngine.parryWindowActive then
            S._parryEngine.blockToken = (S._parryEngine.blockToken or 0) + 1
            S._parryEngine.parryWindowActive = false
            pcall(fireCharRemote, "Block", false)
        end
        if type(S._parryEngine.flushCalibrations) == "function" then
            pcall(S._parryEngine.flushCalibrations, true)
        end
        if type(S._parryEngine.pending) == "table" then
            table.clear(S._parryEngine.pending)
        end
        if type(S._parryEngine.activeProjectiles) == "table" then
            table.clear(S._parryEngine.activeProjectiles)
        end
        if type(S._parryEngine.clearHitboxViz) == "function" then
            pcall(S._parryEngine.clearHitboxViz)
        end
        if type(S._parryEngine.destroyParryHud) == "function" then
            pcall(S._parryEngine.destroyParryHud)
        end
        if type(S._parryEngine.unbindFaceLock) == "function" then
            pcall(S._parryEngine.unbindFaceLock)
        end
    end

    -- Shutdown Lock-On camera/face loops, visuals & hooks
    S.lockOn.enabled = false
    if S._lockOn and type(S._lockOn.shutdown) == "function" then
        pcall(S._lockOn.shutdown)
    end

    -- Restore Projectiles.Simulation hooks (Simulate + Steer + ApplySteer)
    if S.hookedProjSim and type(S.hookedProjSim.mod) == "table" then
        if type(S.hookedProjSim.orig) == "function" then
            pcall(function() S.hookedProjSim.mod.Simulate = S.hookedProjSim.orig end)
        end
        if type(S.hookedProjSim.origSteer) == "function" then
            pcall(function() S.hookedProjSim.mod.Steer = S.hookedProjSim.origSteer end)
        end
        if type(S.hookedProjSim.origApplySteer) == "function" then
            pcall(function() S.hookedProjSim.mod.ApplySteer = S.hookedProjSim.origApplySteer end)
        end
        S.hookedProjSim = nil
    end

    -- Restore SkillEffects / CriticalEffects / MobEffects / MobSkills hooks in reverse LIFO order
    if type(S.hookedSkillFx) == "table" then
        for i = #S.hookedSkillFx, 1, -1 do
            local rec = S.hookedSkillFx[i]
            if type(rec.mod) == "table" and rec.fnName and type(rec.orig) == "function" then
                pcall(function() rec.mod[rec.fnName] = rec.orig end)
            end
        end
        S.hookedSkillFx = nil
    end

    -- Restore CharacterEffects hooks
    if S.hookedCE and type(S.hookedCE.mod) == "table" and type(S.hookedCE.orig) == "table" then
        for name, origFn in pairs(S.hookedCE.orig) do
            pcall(function() S.hookedCE.mod[name] = origFn end)
        end
        S.hookedCE = nil
    end

    -- Restore Dialogue hook
    if S.hookedDialogue and type(S.hookedDialogue.mod) == "table" and S.hookedDialogue.orig then
        pcall(function() S.hookedDialogue.mod.DisplayCurrentDialogue = S.hookedDialogue.orig end)
        S.hookedDialogue = nil
    end

    for _, conn in ipairs(S.connections) do
        pcall(function() conn:Disconnect() end)
    end
    table.clear(S.connections)

    for _, co in ipairs(S.tasks) do
        if co ~= coroutine.running() then
            pcall(task.cancel, co)
        end
    end
    table.clear(S.tasks)

    if S.library then
        pcall(function() S.library:Unload() end)
        pcall(function()
            if S.library.ScreenGui then
                S.library.ScreenGui:Destroy()
            end
        end)
    end
end

