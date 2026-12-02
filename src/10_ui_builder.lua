-- ============================================================================
-- BEVERLYLIB UI BUILDER (v2.3.0 STREAMLINED UX, RICHTEXT & PROGRESSIVE DISCLOSURE)
-- ============================================================================
local function buildUI()
    -- Destroy any lingering duplicate hub ScreenGui from previous executions
    for _, root in ipairs({ type(gethui) == "function" and gethui() or nil, CoreGui }) do
        if root then
            for _, child in ipairs(root:GetChildren()) do
                if child:IsA("ScreenGui") and (child:GetAttribute("BeverlyHubOwner") == "FourBlues" or child.Name == "Obsidian") then
                    pcall(function() child:Destroy() end)
                end
            end
        end
    end

    local library = libraryLoader()
    restoreExecutorContext()
    S.library = library

    if library.ScreenGui then
        library.ScreenGui.Enabled = true
        library.ScreenGui:SetAttribute("BeverlyHubOwner", "FourBlues")
    end

    local function escRich(str)
        return tostring(str or "-"):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")
    end

    local function fmtBadge(key, val, sub)
        local out = string.format('<font color="#8e8e96">%s</font>  <b>%s</b>', escRich(key), escRich(val))
        if sub and sub ~= "" then
            out = out .. string.format('  <font color="#8e8e96">·  %s</font>', escRich(sub))
        end
        return out
    end

    local function bindMulti(box, idx, info, applyMap)
        info.Multi = true
        local userCb = info.Callback
        info.Callback = function(map)
            local m = type(map) == "table" and map or {}
            applyMap(m)
            if userCb then userCb(m) end
        end
        local dd = box:AddDropdown(idx, info)
        if dd and type(dd.Value) == "table" then
            pcall(applyMap, dd.Value)
        end
        return dd
    end

    local function applyTheme(themeName)
        local chosen = UI_THEMES[themeName] and themeName or DEFAULT_UI_THEME
        local preset = UI_THEMES[chosen]
        S.uiPrefs.theme = chosen
        library.IsLightTheme = preset.light == true
        for k, col in pairs(preset.palette) do
            library.Scheme[k] = col
        end
        pcall(function() library:UpdateColorsUsingRegistry() end)
        pcall(S._radar.refreshTheme)
        pcall(S._hakiHud.refreshTheme)
        pcall(function() if S._lockOn and S._lockOn.refreshTheme then S._lockOn.refreshTheme() end end)
    end
    applyTheme(S.uiPrefs.theme)

    local function resolveHakiTrainerPos(islandName, trainerName, fallbackVec)
        local regions = Workspace:FindFirstChild("Map") and Workspace.Map:FindFirstChild("Regions")
        local r = regions and regions:FindFirstChild(islandName)
        local pp = r and r:FindFirstChild("ProximityPrompts")
        local hf = pp and pp:FindFirstChild("Haki")
        local t = hf and hf:FindFirstChild(trainerName)
        local p = t and getModelPosition(t)
        return p or fallbackVec
    end

    local function findStreamedFruitDealer()
        local regions = Workspace:FindFirstChild("Map") and Workspace.Map:FindFirstChild("Regions")
        if regions then
            for _, r in ipairs(regions:GetChildren()) do
                local pp = r:FindFirstChild("ProximityPrompts")
                if pp then
                    local stores = pp:FindFirstChild("Stores")
                    if stores then
                        local fd = stores:FindFirstChild("FruitDealer")
                        if fd then
                            local pos = getModelPosition(fd)
                            if pos then return pos, r.Name, fd end
                        end
                    end
                    for _, d in ipairs(pp:GetDescendants()) do
                        if d:IsA("Model") then
                            local nl = d.Name:lower()
                            local dn = tostring(d:GetAttribute("DialogueDisplayName") or d:GetAttribute("DisplayName") or ""):lower()
                            if nl == "fruitdealer" or nl:find("dorran", 1, true) or dn:find("dorran", 1, true) then
                                local pos = getModelPosition(d)
                                if pos then return pos, r.Name, d end
                            end
                        end
                    end
                end
            end
        end
        local eff = Workspace:FindFirstChild("Effects")
        local efd = eff and eff:FindFirstChild("FruitDealer")
        if efd then
            local part = efd:IsA("BasePart") and efd
                or (efd:IsA("Model") and (efd:FindFirstChild("HumanoidRootPart") or efd.PrimaryPart))
                or efd:FindFirstChildWhichIsA("BasePart", true)
            if part and part.Position.Magnitude > 5 then
                local mdl = part:FindFirstAncestorOfClass("Model") or efd
                return part.Position, "Live", mdl
            end
        end
        return nil, nil, nil
    end

    local function landFacingDealer(pos, mdl, regionName)
        local char = getChar()
        local cf = mdl and mdl.GetPivot and select(2, pcall(mdl.GetPivot, mdl)) or nil
        local dest = (typeof(cf) == "CFrame") and (cf.Position + cf.LookVector * 5 + Vector3.new(0, 3, 0)) or (pos + Vector3.new(0, 3, 4))
        local params = RaycastParams.new()
        params.FilterType = Enum.RaycastFilterType.Exclude
        params.FilterDescendantsInstances = char and { char } or {}
        local res = Workspace:Raycast(dest + Vector3.new(0, 20, 0), Vector3.new(0, -80, 0), params)
        if res and res.Instance and res.Instance:IsA("BasePart") and res.Instance.CanCollide and res.Instance.Name ~= "Water" then
            dest = Vector3.new(dest.X, res.Position.Y + 3.2, dest.Z)
        end
        local finalCF = CFrame.lookAt(dest, Vector3.new(pos.X, dest.Y, pos.Z))
        releaseUnderHoldSafely(finalCF)
        S.world.lastDealerPos = pos
        S.world.lastDealerRegion = regionName
        S.world.lastDealerSeenAt = os.clock()
        library:Notify("Found Dorran Pith on " .. tostring(regionName), 4)
        pcall(function()
            local sm = require(LocalPlayer.PlayerGui.MainGui.Store)
            if sm and type(sm.Open) == "function" then sm.Open("FruitDealer") end
        end)
    end

    -- Live Watcher: alert immediately whenever Dorran Pith streams in near you
    do
        local lastDealerAlertAt = 0
        local function onPossibleDealer(inst)
            if not S.live or S.unloading or not inst then return end
            local nl = inst.Name:lower()
            local dn = tostring(inst:GetAttribute("DialogueDisplayName") or inst:GetAttribute("DisplayName") or ""):lower()
            if nl == "fruitdealer" or nl:find("dorran", 1, true) or dn:find("dorran", 1, true) then
                task.defer(function()
                    if not inst.Parent then return end
                    local pos = getModelPosition(inst)
                    if not pos then return end
                    local regName = "Unknown"
                    local cur = inst.Parent
                    local regions = Workspace:FindFirstChild("Map") and Workspace.Map:FindFirstChild("Regions")
                    while cur and cur ~= Workspace do
                        if cur.Parent == regions then regName = cur.Name; break end
                        cur = cur.Parent
                    end
                    S.world.lastDealerPos = pos
                    S.world.lastDealerRegion = regName
                    S.world.lastDealerSeenAt = os.clock()
                    local now = os.clock()
                    if now - lastDealerAlertAt >= 20 then
                        lastDealerAlertAt = now
                        library:Notify("Fruit Dealer spotted on " .. tostring(regName), 6)
                    end
                end)
            end
        end
        local regions = Workspace:FindFirstChild("Map") and Workspace.Map:FindFirstChild("Regions")
        if regions then addConn(regions.DescendantAdded:Connect(onPossibleDealer)) end
        local eff = Workspace:FindFirstChild("Effects")
        if eff then addConn(eff.ChildAdded:Connect(onPossibleDealer)) end
    end

    local function findAndTPToFruitDealer()
        if S.world.dealerScanning then
            S.world.dealerScanning = false
            library:Notify("Fruit Dealer scan cancelled", 2)
            return
        end

        local pos, regionName, mdl = findStreamedFruitDealer()
        if pos then
            landFacingDealer(pos, mdl, regionName)
            return
        end

        S.world.dealerScanning = true
        local hrp = getHRP()
        local savedCF = hrp and hrp.CFrame or nil

        if S.world.lastDealerPos and (os.clock() - (S.world.lastDealerSeenAt or 0)) <= 90 then
            setUnderHold(CFrame.new(S.world.lastDealerPos + Vector3.new(0, 12, 0)))
            task.wait(0.8)
            pos, regionName, mdl = findStreamedFruitDealer()
            if pos then
                S.world.dealerScanning = false
                landFacingDealer(pos, mdl, regionName)
                return
            end
        end

        local grid = {}
        local function addGridPoint(rName, pt)
            for _, ex in ipairs(grid) do
                if (ex.pos - pt).Magnitude < 420 then return end
            end
            table.insert(grid, { name = rName, pos = pt })
        end

        local regions = Workspace:FindFirstChild("Map") and Workspace.Map:FindFirstChild("Regions")
        local order = { "Goa Kingdom", "Shells Town", "Loguetown", "Arlong Park", "Alabasta", "Marrow Island", "Marine Outpost", "Armament Island", "Observation Island", "Thriller Bark", "Skypiea", "Goa Forest" }
        local regMap = {}
        if regions then
            for _, r in ipairs(regions:GetChildren()) do regMap[r.Name] = r end
        end

        addGridPoint("Goa Kingdom", Vector3.new(-1905, 45, 160))
        addGridPoint("Armament Island", Vector3.new(-4838, 435, 11294))
        addGridPoint("Observation Island", Vector3.new(1186, 600, 8983))
        for _, hi in ipairs(HOP_ISLANDS) do
            local rn = hi.name:gsub("%s*%b()", "")
            addGridPoint(rn, hi.pos + Vector3.new(0, 30, 0))
        end

        for _, rName in ipairs(order) do
            local r = regMap[rName]
            local corners = r and r:FindFirstChild("Corners")
            local minX, maxX, minZ, maxZ, cnt = math.huge, -math.huge, math.huge, -math.huge, 0
            if corners then
                for _, p in ipairs(corners:GetDescendants()) do
                    if p:IsA("BasePart") then
                        local cp = p.Position
                        minX, maxX = math.min(minX, cp.X), math.max(maxX, cp.X)
                        minZ, maxZ = math.min(minZ, cp.Z), math.max(maxZ, cp.Z)
                        cnt = cnt + 1
                    end
                end
            end
            if cnt >= 2 then
                local scanY = (rName == "Skypiea") and 4710 or 45
                local spanX = maxX - minX
                local spanZ = maxZ - minZ
                local step = (rName == "Observation Island") and 900 or 680
                local nx = math.max(1, math.min(7, math.ceil(spanX / step)))
                local nz = math.max(1, math.min(7, math.ceil(spanZ / step)))
                for ix = 1, nx do
                    local x = minX + spanX * ((ix - 0.5) / nx)
                    for iz = 1, nz do
                        local z = minZ + spanZ * ((iz - 0.5) / nz)
                        addGridPoint(rName, Vector3.new(x, scanY, z))
                    end
                end
            end
        end

        library:Notify(string.format("Scanning %d points across 12 islands (click again to stop)...", #grid), 4)

        local lastRegionName = nil
        local rayParams = RaycastParams.new()
        rayParams.FilterType = Enum.RaycastFilterType.Exclude
        local myChar = getChar()
        rayParams.FilterDescendantsInstances = myChar and { myChar } or {}

        for idx, cell in ipairs(grid) do
            if not S.live or S.unloading or not S.world.dealerScanning then break end
            local isNewIsland = (cell.name ~= lastRegionName)
            lastRegionName = cell.name
            task.spawn(function()
                pcall(LocalPlayer.RequestStreamAroundAsync, LocalPlayer, cell.pos)
            end)
            setUnderHold(CFrame.new(cell.pos))

            local maxDwell = isNewIsland and 1.25 or 0.70
            local t0 = os.clock()
            local landChecked = false
            while os.clock() - t0 < maxDwell do
                if not S.live or S.unloading or not S.world.dealerScanning then break end
                pos, regionName, mdl = findStreamedFruitDealer()
                if pos then break end
                if (not isNewIsland) and (not landChecked) and (os.clock() - t0 >= 0.35) then
                    landChecked = true
                    local hit = Workspace:Raycast(cell.pos + Vector3.new(0, 120, 0), Vector3.new(0, -260, 0), rayParams)
                    if not hit or (hit.Instance and hit.Instance.Name == "Water") then
                        maxDwell = 0.42
                    end
                end
                task.wait(0.10)
            end
            if pos then break end
            if isNewIsland then
                S.world.dealerStatus = string.format("Scanning %s (%d/%d)", cell.name, idx, #grid)
            end
        end

        S.world.dealerScanning = false
        if pos then
            landFacingDealer(pos, mdl, regionName)
        else
            releaseUnderHoldSafely(savedCF)
            library:Notify("Dorran Pith is currently roaming between islands", 4)
        end
    end

    local function getActiveStatusLine()
        if S.farm.healingNow then
            return "Sky Heal"
        elseif S.ship.enabled then
            return "Ship · " .. tostring(S.ship.status)
        elseif S.islandBoss.enabled then
            return "Island Boss · " .. tostring(S.islandBoss.status)
        elseif S.fish.enabled then
            return "Fishing · " .. tostring(S.fish.status)
        elseif S.outpost.enabled then
            return "Outpost · " .. tostring(S.outpost.status)
        elseif S.story.enabled then
            return "Story · " .. tostring(S.story.status)
        elseif S.mission.enabled then
            return "Mission · " .. tostring(S.mission.status)
        elseif S.world.autoHopLoot then
            return "Loot · " .. tostring(S.world.hopStatus)
        elseif S.farm.autoBoss then
            return "Boss · " .. tostring(S.farm.specificBoss)
        elseif S.farm.enabled then
            return "Farm · " .. tostring(S.farm.mode)
        end
        return "Idle"
    end

    local function syncWindowStatus()
        pcall(function()
            local line = getActiveStatusLine()
            S.window:SetScriptStatus(line ~= "Idle" and "Running" or "Idle", line ~= "Idle" and line or "Ready")
        end)
    end

    local window = library:CreateWindow({
        Title = "Beverly Hub",
        Version = "THE FOUR BLUES v" .. S.version,
        TabLayout = "Side",
        Username = true,
        AdaptiveColumns = true,
        ScriptStatus = true,
        ScriptHeartbeatTimeout = 12,
        GlobalSearch = true,
        Badge = "v" .. S.version,
        Footer = "",
        FooterLeft = "RightShift · Menu    Ctrl+K · Search",
        FooterRight = "v" .. S.version,
        Size = UDim2.fromOffset(825, 555),
        Center = true,
        AutoShow = true,
        CornerRadius = 10,
        ToggleButtonIcon = "layout-grid",
        Resizable = true,
        NotifySide = "Right",
        ToggleKeybind = Enum.KeyCode.RightShift,
    })
    S.window = window
    syncWindowStatus()

    local function stopAllAutomations()
        API.StopAllAutomations("All automation stopped")
        syncWindowStatus()
    end

    -- ========================================================================
    -- SIDEBAR NAVIGATION (10 FOCUSED TABS ACROSS 5 CATEGORIES)
    -- ========================================================================
    S._factionUI = {}

    local catFarm = window:AddCategory("Auto Farm")
    local mobTab = catFarm:AddTab("Mob & Boss", "swords", "Mob & Boss farming, shared combat profile, Island Boss & InstaKill")
    local questTab = catFarm:AddTab("Quests & Faction", "compass", "Main Story, Missions, Outposts & Pirate/Marine rank progression")
    local seaTab = catFarm:AddTab("Sea & Fishing", "ship", "Naval Hunt Orders, ship boarding & Auto Fishing")

    local catCombat = window:AddCategory("Combat & Haki")
    local parryTab = catCombat:AddTab("Parry & Defense", "shield", "Precision Auto Parry, Smart Evade, 3D Hitbox & Combat Log")
    local lockTab = catCombat:AddTab("Lock-On", "crosshair", "Camera Lock, Face Target, Skill Aim Redirect & Reticle")
    local hakiTab = catCombat:AddTab("Haki & Stats", "flame", "Buso, Ken, Emission, Conqueror Farm, Obs Trial & Stat Points")

    local catWorld = window:AddCategory("World & Visuals")
    local worldTab = catWorld:AddTab("World & Teleports", "map-pin", "Stealth Chest/Fruit sweep, Fruit Notifier, Dealer & Teleports")
    local espTab = catWorld:AddTab("ESP & Visuals", "eye", "Drawing ESP, Camera & Lighting mods, and Player Radar")

    local catPlayer = window:AddCategory("Player & Safety")
    local playerTab = catPlayer:AddTab("Player & Safety", "shield-check", "Mobility, Survival QoL, Staff Guard, Server Hop & Webhooks")

    local catSys = window:AddCategory("System")
    local settingsTab = catSys:AddTab("Settings", "settings", "Configs, Themes, Redeem Codes & Account Summary")

    -- ========================================================================
    -- 1. MOB & BOSS FARM (+ SHARED COMBAT PROFILE, ISLAND BOSS & INSTAKILL)
    -- ========================================================================
    local mobBox = mobTab:AddGroupbox({ Side = "Left", Name = "Mob & Boss Farm", IconName = "zap" })
    local lblAutoLive = mobBox:AddLabel({ Text = fmtBadge("Status", "Idle"), DoesWrap = false, Size = 13 })

    local tglAutoFarm = mobBox:AddToggle("FBAutoFarm", {
        Text = "Auto Farm Mob",
        Default = false,
        Callback = function(v)
            S.farm.enabled = v
            if not v and not S.farm.autoBoss and not S.mission.enabled and not S.story.enabled and not S.outpost.enabled then
                currentFarmTarget = nil
                cancelMove()
            end
            syncWindowStatus()
        end,
    })
    tglAutoFarm:AddKeyPicker("FBAutoFarmKey", {
        Default = "None",
        Mode = "Toggle",
        SyncToggleState = true,
        Text = "Auto Farm Mob",
    })

    local ddFarmMode = mobBox:AddDropdown("FBFarmMode", {
        Text = "Target Mode",
        Values = { "Nearest Mob", "Quest Target", "Specific Mob", "Bosses Only" },
        Default = "Nearest Mob",
        Callback = function(v)
            S.farm.mode = v
            currentFarmTarget = nil
        end,
    })

    local depSpecMob = mobBox:AddDependencyBox()
    local mobDrop = depSpecMob:AddDropdown("FBSpecificMob", {
        Text = "Mob Type",
        Values = getAvailableMobTypes(),
        Default = 1,
        Searchable = true,
        Callback = function(v)
            S.farm.specificMob = v
            currentFarmTarget = nil
        end,
    })
    depSpecMob:SetupDependencies({ { ddFarmMode, "Specific Mob" } })

    mobBox:AddDropdown("FBFarmPos", {
        Text = "Attack Position",
        Values = { "Below", "Above", "Behind" },
        Default = "Above",
        Callback = function(v) S.farm.positionMode = v end,
    })
    mobBox:AddSlider("FBFarmDist", {
        Text = "Offset Distance",
        Default = 8,
        Min = 2.5,
        Max = 15,
        Rounding = 1,
        Compact = true,
        Suffix = " studs",
        Callback = function(v) S.farm.distance = v end,
    })
    mobBox:AddSlider("FBFarmRange", {
        Text = "Scan Radius",
        Default = 50,
        Min = 25,
        Max = 1500,
        Rounding = 0,
        Compact = true,
        Suffix = " studs",
        Tooltip = "Maximum distance to acquire mobs. Set to 1500 studs to scan the entire streamed island.",
        Callback = function(v)
            S.farm.maxRange = v
            currentFarmTarget = nil
        end,
    })

    mobBox:AddDivider("Boss Target")
    mobBox:AddToggle("FBAutoBoss", {
        Text = "Auto Farm Boss",
        Default = false,
        Callback = function(v)
            S.farm.autoBoss = v
            currentFarmTarget = nil
            if not v and not S.farm.enabled and not S.mission.enabled and not S.story.enabled and not S.outpost.enabled then
                cancelMove()
            end
            syncWindowStatus()
        end,
    })
    local bossDrop = mobBox:AddDropdown("FBSpecificBoss", {
        Text = "Boss Selection",
        Values = getAvailableBosses(),
        Default = "Any Nearest Boss",
        Searchable = true,
        Callback = function(v)
            S.farm.specificBoss = v
            currentFarmTarget = nil
        end,
    })
    mobBox:AddToggle("FBBossHop", {
        Text = "Server Hop If Unspawned",
        Default = false,
        Callback = function(v) S.farm.bossServerHop = v end,
    })

    local tglSkyHeal = mobBox:AddToggle("FBHealSky", {
        Text = "Sky Retreat Heal",
        Default = false,
        Tooltip = "Temporarily retreats high above enemies until HP recovers when health drops below threshold.",
        Callback = function(v)
            S.farm.healInSky = v
            if not v then S.farm.healingNow = false end
        end,
    })
    local depSkyHeal = mobBox:AddDependencyBox()
    depSkyHeal:AddSlider("FBHealPct", {
        Text = "Retreat Below HP",
        Default = 35,
        Min = 10,
        Max = 75,
        Rounding = 0,
        Compact = true,
        Suffix = "%",
        Callback = function(v) S.farm.healThreshold = v end,
    })
    depSkyHeal:SetupDependencies({ { tglSkyHeal, true } })

    -- Right Top: Unified Combat Profile
    local combatBox = mobTab:AddGroupbox({ Side = "Right", Name = "Combat Profile", IconName = "swords" })
    bindMulti(combatBox, "FBCombatActions", {
        Text = "Combat Actions",
        Values = { "Auto M1", "Fast M1", "Auto Critical", "Auto Skills", "Auto Equip Weapon", "Auto Execute" },
        Default = { "Auto M1", "Fast M1", "Auto Equip Weapon" },
        Tooltip = "Shared combat behavior across Mob Farm, Boss Farm, Island Boss & Ship Boarding. Fast M1 removes client swing cooldown gaps.",
    }, function(m)
        S.farm.autoM1 = m["Auto M1"] == true
        S.farm.fastM1 = m["Fast M1"] == true
        S.farm.autoCritical = m["Auto Critical"] == true
        local skills = m["Auto Skills"] == true
        local equip = m["Auto Equip Weapon"] == true
        S.farm.autoSkills = skills
        S.islandBoss.useSkills = skills
        S.ship.useSkills = skills
        S.farm.autoEquipWeapon = equip
        S.ship.autoEquipWeapon = equip
        S.farm.autoExecute = m["Auto Execute"] == true
    end)
    combatBox:AddButton({ Text = "Stop All Automation", Risky = true, Func = stopAllAutomations })

    -- Right Bottom: Island Boss & InstaKill Tabbox
    local bossTabbox = mobTab:AddTabbox({ Side = "Right" })
    local ibTab = bossTabbox:AddTab("Island Boss", "skull")
    local ikTab = bossTabbox:AddTab("InstaKill", "flame")

    local lblIslandBoss = ibTab:AddLabel({ Text = fmtBadge("Route", "Idle", "0 Kills"), DoesWrap = false, Size = 13 })
    ibTab:AddToggle("FBAutoIslandBoss", {
        Text = "Auto Island Boss",
        Default = false,
        Tooltip = "Streams across islands, activates boss Sigils, fights safely from below, and loots Boss War Chests.",
        Callback = function(v)
            S.islandBoss.enabled = v
            if not v then
                if underHoldCF and not S.outpost.enabled and not S.world.autoHopLoot and not S.ship.enabled then
                    releaseUnderHoldSafely(nil)
                end
                S.islandBoss.status = "Idle"
            end
            syncWindowStatus()
        end,
    })
    ibTab:AddDropdown("FBIslandBossTarget", {
        Text = "Boss Route",
        Values = (S._islandBoss and S._islandBoss.getTargetValues and S._islandBoss.getTargetValues()) or { "All Island Bosses" },
        Default = "All Island Bosses",
        Callback = function(v) S.islandBoss.target = v end,
    })
    bindMulti(ibTab, "FBIslandBossOpts", {
        Text = "Route Options",
        Values = { "Activate Boss Sigils", "Loot Boss Chest", "Server Hop When Cleared" },
        Default = { "Activate Boss Sigils", "Loot Boss Chest" },
    }, function(m)
        S.islandBoss.autoActivateSigil = m["Activate Boss Sigils"] == true
        S.islandBoss.lootChest = m["Loot Boss Chest"] == true
        S.islandBoss.serverHopIfAllDead = m["Server Hop When Cleared"] == true
    end)
    ibTab:AddSlider("FBIslandBossDepth", {
        Text = "Under-Boss Depth",
        Default = 8.5,
        Min = 5.0,
        Max = 15.0,
        Rounding = 1,
        Compact = true,
        Suffix = " studs",
        Callback = function(v) S.islandBoss.underDepth = v end,
    })
    ibTab:AddSlider("FBIslandBossPostWait", {
        Text = "Chest Loot Wait",
        Default = 5,
        Min = 1,
        Max = 15,
        Rounding = 0,
        Compact = true,
        Suffix = " s",
        Callback = function(v) S.islandBoss.postKillWait = v end,
    })

    S._factionUI.instaKillStatus = ikTab:AddLabel({ Text = fmtBadge("InstaKill", "Off", "0 Owned"), DoesWrap = false, Size = 13 })
    local tglInstaKill = ikTab:AddToggle("FBInstaKill", {
        Text = "InstaKill Owned Mobs",
        Default = false,
        Tooltip = "Instantly eliminates mobs under your client's Network Ownership once HP drops below threshold.",
        Callback = function(v) S.farm.instaKill = v end,
    })
    local depInstaKill = ikTab:AddDependencyBox()
    depInstaKill:AddToggle("FBViewNetOwner", {
        Text = "Highlight Network Ownership",
        Default = false,
        Tooltip = "Green = Owned by you (InstaKill active), Red = Server/Other player owned.",
        Callback = function(v)
            S.farm.viewNetOwner = v
            if not v and S._instaKill and S._instaKill.clearHighlights then
                S._instaKill.clearHighlights()
            end
        end,
    })
    depInstaKill:AddSlider("FBInstaKillThreshold", {
        Text = "Trigger Below HP",
        Default = 80,
        Min = 10,
        Max = 100,
        Rounding = 0,
        Compact = true,
        Suffix = "%",
        Callback = function(v) S.farm.instaKillThreshold = v end,
    })
    local IK_METHOD_MAP = {
        ["Zero Health"] = "Health (0)",
        ["Void Drop"] = "Void (-5000)",
        ["Hybrid"] = "Hybrid (Health + Void)",
    }
    depInstaKill:AddDropdown("FBInstaKillMethod", {
        Text = "Elimination Method",
        Values = { "Zero Health", "Void Drop", "Hybrid" },
        Default = "Zero Health",
        Tooltip = "Zero Health sets Humanoid.Health = 0; Void Drop teleports owned root to Y = -5000.",
        Callback = function(v) S.farm.instaKillMethod = IK_METHOD_MAP[v] or "Health (0)" end,
    })
    depInstaKill:AddSlider("FBInstaKillRange", {
        Text = "Ownership Scan Radius",
        Default = 150,
        Min = 30,
        Max = 400,
        Rounding = 0,
        Compact = true,
        Suffix = " studs",
        Callback = function(v) S.farm.instaKillRange = v end,
    })
    depInstaKill:SetupDependencies({ { tglInstaKill, true } })

    -- ========================================================================
    -- 2. QUESTS & FACTION (STORY, MISSIONS, OUTPOST & FACTION RANKING)
    -- ========================================================================
    local storyBox = questTab:AddGroupbox({ Side = "Left", Name = "Story, Missions & Outpost", IconName = "flag" })
    local lblStoryLive = storyBox:AddLabel({ Text = fmtBadge("Quest", "Idle", "0 Done"), DoesWrap = true, Size = 13 })

    storyBox:AddToggle("FBAutoStory", {
        Text = "Auto Main Story",
        Default = false,
        Tooltip = "All-arc story runner: dialogue, 7 minigames, cutscene skip, safe glide, under-farm combat & anti-stuck recovery.",
        Callback = function(v)
            S.story.enabled = v
            if v then
                cancelMove()
                if S._story and S._story.reset then S._story.reset(false) end
            else
                if S._story and S._story.reset then S._story.reset(false) end
            end
            syncWindowStatus()
        end,
    })
    storyBox:AddDropdown("FBStoryArc", {
        Text = "Story Arc",
        Values = STORY_ARCS,
        Default = "Auto (Active / Next Story)",
        Callback = function(v) S.story.arc = v end,
    })
    bindMulti(storyBox, "FBStoryAssists", {
        Text = "Story Assists",
        Values = { "Complete Minigames", "Skip Cutscenes", "Under-Farm Bosses", "Anti-Stuck Skip" },
        Default = { "Complete Minigames", "Skip Cutscenes", "Under-Farm Bosses", "Anti-Stuck Skip" },
        Tooltip = "Automates all 7 story minigames, skips cutscenes, fights duel bosses from below, and rotates past gated steps after 28s.",
    }, function(m)
        S.story.autoMinigames = m["Complete Minigames"] == true
        S.story.autoSkipCutscene = m["Skip Cutscenes"] == true
        S.story.useUnderFarm = m["Under-Farm Bosses"] == true
        S.story.antiStuckSkip = m["Anti-Stuck Skip"] == true
    end)
    storyBox:AddToggle("FBStoryDialogue", {
        Text = "Always Skip Dialogue",
        Default = false,
        Tooltip = "Automatically advances NPC dialogue even when Auto Main Story is turned off.",
        Callback = function(v) S.story.autoDialogue = v end,
    })
    storyBox:AddButton({
        Text = "Clear Skipped Quests",
        Func = function()
            if S._story and S._story.clearSkips then S._story.clearSkips() end
            library:Notify("Story skip cooldowns cleared", 2)
        end,
    })

    storyBox:AddDivider("Missions & Outposts")
    local tglMission = storyBox:AddToggle("FBAutoMission", {
        Text = "Auto Mission Queue",
        Default = false,
        Callback = function(v)
            S.mission.enabled = v
            if not v then
                currentMissionTarget = nil
                if not S.farm.enabled and not S.farm.autoBoss and not S.story.enabled and not S.outpost.enabled then
                    cancelMove()
                end
            end
            syncWindowStatus()
        end,
    })
    local depMission = storyBox:AddDependencyBox()
    depMission:AddDropdown("FBMissionMode", {
        Text = "Mission Queue Type",
        Values = { "PvE", "PvP" },
        Default = "PvE",
        Callback = function(v) S.mission.mode = v end,
    })
    depMission:SetupDependencies({ { tglMission, true } })

    local tglOutpost = storyBox:AddToggle("FBAutoOutpost", {
        Text = "Auto Capture Outpost",
        Default = false,
        Tooltip = "Captures faction outposts stealthily from below ground and auto-claims spoils.",
        Callback = function(v)
            S.outpost.enabled = v
            if not v then
                releaseUnderHoldSafely(outpostSavedReturnCF)
                outpostSavedReturnCF = nil
                S.outpost.status = "Idle"
            end
            syncWindowStatus()
        end,
    })
    local depOutpost = storyBox:AddDependencyBox()
    depOutpost:AddDropdown("FBOutpostTarget", {
        Text = "Outpost Selection",
        Values = getOutpostDropdownList(),
        Default = "Auto (Best Purse)",
        Callback = function(v) S.outpost.target = v end,
    })
    depOutpost:AddSlider("FBOutpostDepth", {
        Text = "Stealth Hang Depth",
        Default = 9,
        Min = 4,
        Max = 22,
        Rounding = 1,
        Compact = true,
        Suffix = " studs",
        Callback = function(v) S.outpost.hangDepth = v end,
    })
    depOutpost:SetupDependencies({ { tglOutpost, true } })

    -- Right: Faction Mode & Rank Controls
    local facRight = questTab:AddGroupbox({ Side = "Right", Name = "Faction & Rank", IconName = "shield" })
    S._factionUI.header = facRight:AddLabel({ Text = fmtBadge("Faction", "Auto"), DoesWrap = true, Size = 13 })
    S._factionUI.prog = facRight:AddLabel({ Text = "Loading faction progression...", DoesWrap = true, Size = 12 })

    facRight:AddDropdown("FBFactionMode", {
        Text = "Faction Mode",
        Values = { "Auto (Detect)", "Marine", "Pirate" },
        Default = S.faction.mode,
        Tooltip = "Automatically detects your account faction, or manually overrides targeting rules.",
        Callback = function(v)
            S.faction.mode = v
            local resolved = S._faction.getActiveMode()
            if resolved == "Marine" and S._faction.getActual() == "Marine" then
                S._faction.syncTakedownSetting(S.faction.marineTakedownJail)
            end
            currentFarmTarget = nil
            syncWindowStatus()
        end,
    })
    facRight:AddButton("Apply Recommended Faction Preset", function()
        API.ApplyFactionPreset(S.faction.mode)
    end)

    local facTabbox = questTab:AddTabbox({ Side = "Right" })
    local marineSub = facTabbox:AddTab("Marine", "shield-check")
    local pirateSub = facTabbox:AddTab("Pirate", "skull")

    marineSub:AddToggle("FBMarineSkipFriendly", {
        Text = "Skip Friendly Marines",
        Default = true,
        Tooltip = "Skips Marine patrol/guard NPCs during Auto Farm, Story & Ship scans.",
        Callback = function(v)
            S.faction.skipFriendlyMarineMobs = v
            currentFarmTarget = nil
        end,
    })
    marineSub:AddToggle("FBMarinePrioPirate", {
        Text = "Prioritize Pirate Mobs",
        Default = true,
        Tooltip = "Targets Pirate NPCs first to speed up promotion requirements.",
        Callback = function(v)
            S.faction.prioritizePirateMobs = v
            currentFarmTarget = nil
        end,
    })
    marineSub:AddToggle("FBMarineMisconductGuard", {
        Text = "Misconduct Guard",
        Default = true,
        Tooltip = "Prevents accidental grips on friendly Marines (-1,500 Merit) and low-level players (-750 Merit).",
        Callback = function(v) S.faction.marineMisconductGuard = v end,
    })
    marineSub:AddToggle("FBMarineTakedownJail", {
        Text = "Jail Takedown Mode",
        Default = LocalPlayer:GetAttribute("MarineTakedownJail") ~= false,
        Tooltip = "Syncs in-game Marine Takedowns: ON = Arrest/Jail, OFF = Lethal Grip.",
        Callback = function(v) S._faction.syncTakedownSetting(v) end,
    })
    marineSub:AddToggle("FBMarineAutoArrest", {
        Text = "Auto Arrest Downed Pirates",
        Default = false,
        Tooltip = "Automatically jails downed Pirate players within 14 studs.",
        Callback = function(v) S.faction.autoArrestDownedPirates = v end,
    })
    marineSub:AddToggle("FBMarineAutoRepeatable", {
        Text = "Auto Repeatable Commissions",
        Default = false,
        Tooltip = "Runs Goa & Shells Town repeatable commissions (Rocxerre, Helena, Miro, Tomas) for Merit.",
        Callback = function(v)
            S.faction.autoRepeatable = v
            if not v then S.faction.repeatableStatus = "Idle" end
            syncWindowStatus()
        end,
    })
    S._factionUI.commStatus = marineSub:AddLabel({ Text = fmtBadge("Commissions", "Idle", "0 Claimed"), DoesWrap = false, Size = 12 })
    marineSub:AddDivider("Marine Actions & Spots")
    marineSub:AddButton("Claim Requisition", function()
        task.spawn(API.ClaimRequisitionNow)
    end):AddButton("Report Bounty Tags", function()
        task.spawn(function() API.TurnInBountyTagsNow("Marine") end)
    end)
    marineSub:AddButton("Marine Outpost", function()
        moveToCFrame(CFrame.new(Vector3.new(-2634, 24, 4130)), true)
        library:Notify("Teleported to Marine Outpost", 2)
    end):AddButton("Captain Smoker", function()
        moveToCFrame(CFrame.new(Vector3.new(5903, 32, 851)), true)
        library:Notify("Teleported to Captain Smoker", 2)
    end)

    pirateSub:AddToggle("FBPiratePrioMarine", {
        Text = "Prioritize Marine Mobs",
        Default = false,
        Callback = function(v)
            S.faction.prioritizeMarineMobs = v
            currentFarmTarget = nil
        end,
    })
    pirateSub:AddDivider("Pirate Actions & Spots")
    pirateSub:AddButton("Cash In Bounty Tags", function()
        task.spawn(function() API.TurnInBountyTagsNow("Pirate") end)
    end):AddButton("Cutlass Yara", function()
        moveToCFrame(CFrame.new(Vector3.new(-2122, 22, 18)), true)
        library:Notify("Teleported to Cutlass Yara", 2)
    end)
    pirateSub:AddButton("Hunt Order Board", function()
        task.spawn(function()
            if S._ship and S._ship.glideToDock then
                S._ship.glideToDock(function() return S.live and not S.unloading end)
            else
                moveToCFrame(CFrame.new(Vector3.new(6546, 20, 1092)), true)
            end
            library:Notify("Teleported to Harbour Hunt Board", 2)
        end)
    end):AddButton("Nana Sorae", function()
        moveToCFrame(CFrame.new(Vector3.new(-7746, 24, 738)), true)
        library:Notify("Teleported to Nana Sorae", 2)
    end)

    -- ========================================================================
    -- 3. SEA & FISHING (AUTO SHIP HUNT + AUTO FISHING)
    -- ========================================================================
    local shipLeft = seaTab:AddGroupbox({ Side = "Left", Name = "Ship Hunt Farm", IconName = "ship" })
    local lblShipLive = shipLeft:AddLabel({ Text = fmtBadge("Ship", "Idle", "0 Cycles"), DoesWrap = false, Size = 13 })

    shipLeft:AddToggle("FBAutoShipFarm", {
        Text = "Auto Ship Farm",
        Default = false,
        Tooltip = "Spawns ship, takes Hunt Order, sails, boards enemy deck from below, loots chests & repeats.",
        Callback = function(v)
            S.ship.enabled = v
            if not v then
                if S._ship and S._ship.resetHelm then S._ship.resetHelm() end
                if underHoldCF and not S.outpost.enabled and not S.world.autoHopLoot then
                    releaseUnderHoldSafely(nil)
                end
                S.ship.status = "Idle"
                S.ship.phase = "Idle"
            end
            syncWindowStatus()
        end,
    })
    local shipBoatDrop = shipLeft:AddDropdown("FBShipBoat", {
        Text = "Ship Model",
        Values = (S._ship and S._ship.getBoatValues and S._ship.getBoatValues()) or { "Auto (Best Owned)" },
        Default = "Auto (Best Owned)",
        Callback = function(v) S.ship.boatId = v end,
    })
    shipLeft:AddDropdown("FBShipOrderTier", {
        Text = "Hunt Order Tier",
        Values = { "Highest Open", "Tier 1", "Tier 2", "Tier 3", "Tier 4" },
        Default = "Highest Open",
        Callback = function(v) S.ship.orderTier = v end,
    })
    shipLeft:AddDropdown("FBShipChoice", {
        Text = "Boarding Reward",
        Values = { "Renown", "Spoils", "Auto (Repair <70%)", "Repair" },
        Default = "Renown",
        Callback = function(v) S.ship.boardingChoice = v end,
    })
    bindMulti(shipLeft, "FBShipOpts", {
        Text = "Sailing & Loot Options",
        Values = { "Boost While Sailing", "Loot Sea Chest" },
        Default = { "Boost While Sailing", "Loot Sea Chest" },
        Tooltip = "Uses ship speed boost while sailing and loots floating sea chests after sinking enemy ships.",
    }, function(m)
        S.ship.useBoost = m["Boost While Sailing"] == true
        S.ship.lootSeaChest = m["Loot Sea Chest"] == true
    end)
    shipLeft:AddSlider("FBShipUnderDepth", {
        Text = "Under-Deck Depth",
        Default = 8.2,
        Min = 5.0,
        Max = 14.0,
        Rounding = 1,
        Compact = true,
        Suffix = " studs",
        Callback = function(v) S.ship.underDepth = v end,
    })
    shipLeft:AddSlider("FBShipLoopDelay", {
        Text = "Cycle Cooldown",
        Default = 10,
        Min = 1,
        Max = 60,
        Rounding = 0,
        Compact = true,
        Suffix = " s",
        Callback = function(v) S.ship.loopDelay = v end,
    })
    shipLeft:AddButton("Refresh Ships", function()
        pcall(function()
            if S._ship and S._ship.getBoatValues then
                shipBoatDrop:SetValues(S._ship.getBoatValues())
            end
        end)
        library:Notify("Owned ships refreshed", 1.8)
    end):AddButton("Harbour Dock", function()
        task.spawn(function()
            if S._ship and S._ship.glideToDock then
                S._ship.glideToDock(function() return S.live and not S.unloading end)
            end
            library:Notify("Landed on Loguetown Harbour Dock", 2)
        end)
    end)
    shipLeft:AddButton("Recall & Spawn Ship", function()
        task.spawn(function()
            local b = (S._ship and S._ship.recallAndSpawn) and S._ship.recallAndSpawn(function() return S.live and not S.unloading end) or nil
            if not S.ship.enabled and not S.outpost.enabled and not S.world.autoHopLoot then
                releaseUnderHoldSafely(CFrame.new(6546, 17, 1092))
            end
            library:Notify(b and ("Ship ready: " .. tostring(b.Name)) or "Ship spawn failed (check dock/cooldown)", 2.2)
        end)
    end)

    local fishRight = seaTab:AddGroupbox({ Side = "Right", Name = "Auto Fishing", IconName = "anchor" })
    local lblFishLive = fishRight:AddLabel({ Text = fmtBadge("Fishing", "Idle", "0 Caught"), DoesWrap = false, Size = 13 })

    fishRight:AddToggle("FBAutoFish", {
        Text = "Auto Fish",
        Default = false,
        Callback = function(v)
            S.fish.enabled = v
            if v then
                fishLastBaitSynced = nil
                fishLastReelToken = nil
                fishReelingActive = false
            else
                S.fish.status = "Idle"
                fishReelingActive = false
            end
            syncWindowStatus()
        end,
    })
    fishRight:AddDropdown("FBFishBait", {
        Text = "Bait Type",
        Values = { "Any (Auto)", "Worm Bait", "Minnow Lure", "Bloodworms", "Shrimp Bits", "Cut Squid" },
        Default = "Any (Auto)",
        Callback = function(v)
            S.fish.baitType = v
            fishLastBaitSynced = nil
        end,
    })
    fishRight:AddDropdown("FBFishMinTier", {
        Text = "Minimum Rarity",
        Values = { "All (Common+)", "Rare+", "Epic+", "Legendary+", "Mythic Only" },
        Default = "All (Common+)",
        Callback = function(v)
            S.fish.minTier = FISH_TIER_MAP[v] or 1
        end,
    })
    bindMulti(fishRight, "FBFishOpts", {
        Text = "Fishing Assists",
        Values = { "Auto Buy Bait", "Perfect Catch Bonus" },
        Default = { "Auto Buy Bait", "Perfect Catch Bonus" },
    }, function(m)
        S.fish.autoBuyBait = m["Auto Buy Bait"] == true
        S.fish.perfectCatch = m["Perfect Catch Bonus"] == true
    end)
    fishRight:AddSlider("FBFishDelay", {
        Text = "Reel Catch Delay",
        Default = 3.15,
        Min = 3.05,
        Max = 5.0,
        Rounding = 2,
        Compact = true,
        Suffix = " s",
        Callback = function(v) S.fish.catchDelay = math.max(3.05, tonumber(v) or 3.15) end,
    })
    fishRight:AddButton("Goa Fisherman Dock", function()
        tpToCFrame(CFrame.new(GOA_FISHERMAN_POS), true)
        library:Notify("Teleported to Goa Fisherman Dock", 2)
    end)

    -- ========================================================================
    -- 4. PARRY & DEFENSE
    -- ========================================================================
    local parryLeft = parryTab:AddGroupbox({ Side = "Left", Name = "Auto Parry & Defense", IconName = "shield" })
    parryLeft:AddToggle("FBAutoParry", {
        Text = "Auto Parry",
        Default = false,
        Tooltip = "Precision multi-layer Auto Parry: AnimID database, GroundTelegraph shapes, SkillEffects hooks, Projectiles & dash-intercept.",
        Callback = function(v) S.parry.autoParry = v end,
    })
    parryLeft:AddToggle("FBDodgeUnparry", {
        Text = "Auto Dodge Unparryables",
        Default = true,
        Tooltip = "Performs Spot Dodge & directional Smart Evade against unparryables, grabs & heavy AoEs.",
        Callback = function(v) S.parry.autoDodgeUnparryable = v end,
    })
    parryLeft:AddToggle("FBParryOrange", {
        Text = "Parry Guardbreaks",
        Default = true,
        Tooltip = "Parries orange guardbreak attacks when posture is safe; automatically dodges if posture >= 72%.",
        Callback = function(v) S.parry.parryOrange = v end,
    })
    parryLeft:AddToggle("FBParryFace", {
        Text = "Face Incoming Attacker",
        Default = true,
        Callback = function(v) S.parry.autoFace = v end,
    })
    parryLeft:AddToggle("FBAutoQTE", {
        Text = "Auto Clash QTE",
        Default = false,
        Callback = function(v) S.parry.autoQTE = v end,
    })

    parryLeft:AddDivider("Timing Calibration")
    parryLeft:AddSlider("FBParryRange", {
        Text = "Detection Range",
        Default = 28,
        Min = 10,
        Max = 60,
        Rounding = 0,
        Compact = true,
        Suffix = " studs",
        Callback = function(v) S.parry.range = v end,
    })
    parryLeft:AddSlider("FBParryLead", {
        Text = "Parry Lead Time",
        Default = 38,
        Min = 10,
        Max = 180,
        Rounding = 0,
        Compact = true,
        Suffix = " ms",
        Callback = function(v) S.parry.leadMs = v end,
    })
    parryLeft:AddSlider("FBParryHold", {
        Text = "Block Hold Window",
        Default = 130,
        Min = 80,
        Max = 300,
        Rounding = 0,
        Compact = true,
        Suffix = " ms",
        Callback = function(v) S.parry.holdMs = v end,
    })

    local parryRight = parryTab:AddGroupbox({ Side = "Right", Name = "Visuals & Combat Log", IconName = "gauge" })
    S._factionUI.parryLogSummary = parryRight:AddLabel({ Text = fmtBadge("Session", "0 Parries", "0 Evades"), DoesWrap = true, Size = 13 })

    parryRight:AddToggle("FBViewAttackHitbox", {
        Text = "3D Hitbox Visualizer",
        Default = false,
        Tooltip = "Renders live attack hitboxes, ground telegraphs, projectile lanes & smart-evade vectors.",
        Callback = function(v)
            S.parry.viewHitbox = v
            if not v and S._parryEngine and S._parryEngine.clearHitboxViz then
                S._parryEngine.clearHitboxViz()
            end
        end,
    })
    parryRight:AddToggle("FBParryLogHud", {
        Text = "Floating Combat Log HUD",
        Default = false,
        Tooltip = "Draggable millisecond combat timing overlay showing PARRY / BLOCK / DODGE / HIT deltas.",
        Callback = function(v)
            S.parry.logHud = v
            if S._parryEngine and S._parryEngine.setParryHudVisible then
                S._parryEngine.setParryHudVisible(v)
            end
        end,
    })
    parryRight:AddDivider("Recent Events")
    S._factionUI.parryLogText = parryRight:AddLabel({ Text = "No combat events logged yet.", DoesWrap = true, Size = 12 })

    parryRight:AddButton("Copy JSON", function()
        if S._parryEngine and S._parryEngine.exportLogsJSON then
            local json = S._parryEngine.exportLogsJSON()
            if type(setclipboard) == "function" then
                pcall(setclipboard, json)
                library:Notify("Copied " .. tostring(#S._parryEngine.logs) .. " log entries", 2.5)
            else
                library:Notify("Clipboard unavailable — use Save File", 2.5)
            end
        end
    end):AddButton("Save File", function()
        if S._parryEngine and S._parryEngine.saveLogsToFile then
            local ok, info = S._parryEngine.saveLogsToFile()
            library:Notify(ok and ("Saved: " .. tostring(info)) or ("Save failed: " .. tostring(info)), 2.8)
        end
    end)
    parryRight:AddButton("Clear Log", function()
        if S._parryEngine and S._parryEngine.clearLogs then
            S._parryEngine.clearLogs()
            library:Notify("Combat log cleared", 1.8)
        end
    end):AddButton("Reset Calibrations", function()
        if S._parryEngine and S._parryEngine.resetCalibrations then
            S._parryEngine.resetCalibrations()
            library:Notify("Empirical calibrations reset", 2)
        end
    end)

    -- ========================================================================
    -- 5. LOCK-ON & TARGET AIM
    -- ========================================================================
    local lockLeft = lockTab:AddGroupbox({ Side = "Left", Name = "Target Lock-On", IconName = "crosshair" })
    S._factionUI.lockOnStatus = lockLeft:AddLabel({ Text = "Lock-On: Unlocked", DoesWrap = true, Size = 13 })

    local tglLockOn = lockLeft:AddToggle("FBLockOn", {
        Text = "Target Lock-On",
        Default = false,
        Tooltip = "Locks camera, character orientation, and skill/projectile aim onto the active target.",
        Callback = function(v)
            if S._lockOn and S._lockOn.setEnabled then
                S._lockOn.setEnabled(v)
            else
                S.lockOn.enabled = v
            end
        end,
    })
    tglLockOn:AddKeyPicker("FBLockOnKey", {
        Default = "F4",
        Mode = "Toggle",
        SyncToggleState = true,
        Text = "Lock-On",
    })

    local btnSwitchTarget = lockLeft:AddButton("Switch Target", function()
        if S._lockOn and S._lockOn.cycle then
            S._lockOn.cycle(1)
        end
    end)
    btnSwitchTarget:AddKeyPicker("FBLockCycleKey", {
        Default = "Y",
        Mode = "Press",
        Text = "Switch Target",
        Callback = function()
            if S._lockOn and S._lockOn.cycle then
                S._lockOn.cycle(1)
            end
        end,
    })
    lockLeft:AddButton("Clear Target", function()
        if S.library and S.library.Toggles and S.library.Toggles.FBLockOn then
            S.library.Toggles.FBLockOn:SetValue(false)
        elseif S._lockOn and S._lockOn.setEnabled then
            S._lockOn.setEnabled(false)
        end
    end)

    bindMulti(lockLeft, "FBLockBehavior", {
        Text = "Lock Components",
        Values = { "Camera Lock", "Face Target", "Skill Aim Redirect", "Aerial Pitch Aim" },
        Default = { "Camera Lock", "Face Target", "Skill Aim Redirect", "Aerial Pitch Aim" },
        Tooltip = "Controls camera tracking, root facing, mouse/projectile target redirection, and 3D mid-air pitch aim.",
    }, function(m)
        S.lockOn.cameraLock = m["Camera Lock"] == true
        S.lockOn.faceTarget = m["Face Target"] == true
        S.lockOn.skillAim = m["Skill Aim Redirect"] == true
        S.lockOn.silentPitch = m["Aerial Pitch Aim"] == true
    end)

    lockLeft:AddDropdown("FBLockTargetMode", {
        Text = "Target Pool",
        Values = { "Players & Mobs", "Players Only", "Mobs Only", "Bosses Only" },
        Default = "Players & Mobs",
        Callback = function(v)
            S.lockOn.targetMode = v
            if S._lockOn and S._lockOn.revalidate then S._lockOn.revalidate() end
        end,
    })
    lockLeft:AddDropdown("FBLockPriority", {
        Text = "Selection Priority",
        Values = { "Cursor / Crosshair", "Nearest Distance", "Lowest HP" },
        Default = "Cursor / Crosshair",
        Callback = function(v) S.lockOn.priority = v end,
    })
    lockLeft:AddDropdown("FBLockAimPart", {
        Text = "Aim Point",
        Values = { "HumanoidRootPart", "Head", "Torso" },
        Default = "HumanoidRootPart",
        Callback = function(v) S.lockOn.aimPart = v end,
    })
    lockLeft:AddDropdown("FBLockOnLost", {
        Text = "On Target Lost",
        Values = { "Switch Next", "Unlock", "Wait Reacquire" },
        Default = "Switch Next",
        Callback = function(v) S.lockOn.onTargetLost = v end,
    })
    bindMulti(lockLeft, "FBLockRules", {
        Text = "Target Filters",
        Values = { "Ignore Friends", "Skip Same Faction", "Skip Downed", "Wall Check" },
        Default = { "Ignore Friends" },
    }, function(m)
        S.lockOn.ignoreFriends = m["Ignore Friends"] == true
        S.lockOn.skipSameFaction = m["Skip Same Faction"] == true
        S.lockOn.skipDowned = m["Skip Downed"] == true
        S.lockOn.wallCheck = m["Wall Check"] == true
        if S._lockOn and S._lockOn.revalidate then S._lockOn.revalidate() end
    end)

    local lockRight = lockTab:AddGroupbox({ Side = "Right", Name = "Aim Tuning & Visuals", IconName = "sliders-horizontal" })
    lockRight:AddSlider("FBLockRange", {
        Text = "Max Lock Distance",
        Default = 250,
        Min = 30,
        Max = 600,
        Rounding = 0,
        Compact = true,
        Suffix = " studs",
        Callback = function(v) S.lockOn.maxRange = v end,
    })

    local tglLockFov = lockRight:AddToggle("FBLockUseFov", {
        Text = "Restrict To FOV Radius",
        Default = true,
        Callback = function(v)
            S.lockOn.useFov = v
            if S._lockOn and S._lockOn.updateVisuals then S._lockOn.updateVisuals() end
        end,
    })
    local depLockFov = lockRight:AddDependencyBox()
    depLockFov:AddSlider("FBLockFov", {
        Text = "FOV Radius",
        Default = 240,
        Min = 40,
        Max = 600,
        Rounding = 0,
        Compact = true,
        Suffix = " px",
        Callback = function(v)
            S.lockOn.fovRadius = v
            if S._lockOn and S._lockOn.updateVisuals then S._lockOn.updateVisuals() end
        end,
    })
    depLockFov:SetupDependencies({ { tglLockFov, true } })

    lockRight:AddSlider("FBLockSmooth", {
        Text = "Camera Smoothness",
        Default = 42,
        Min = 5,
        Max = 100,
        Rounding = 0,
        Compact = true,
        Suffix = "%",
        Callback = function(v) S.lockOn.camSmooth = v end,
    })
    lockRight:AddSlider("FBLockCamOffset", {
        Text = "Camera Height Offset",
        Default = 0.4,
        Min = -3.0,
        Max = 3.0,
        Rounding = 1,
        Compact = true,
        Suffix = " studs",
        Callback = function(v) S.lockOn.camHeightOffset = v end,
    })

    lockRight:AddDivider("Prediction & Indicators")
    local tglLockPred = lockRight:AddToggle("FBLockPrediction", {
        Text = "Velocity Prediction",
        Default = true,
        Callback = function(v) S.lockOn.prediction = v end,
    })
    local depLockPred = lockRight:AddDependencyBox()
    depLockPred:AddToggle("FBLockAutoPing", {
        Text = "Auto Ping Compensation",
        Default = true,
        Callback = function(v) S.lockOn.autoPingPred = v end,
    })
    depLockPred:AddSlider("FBLockPredSec", {
        Text = "Base Prediction Lead",
        Default = 0.11,
        Min = 0.00,
        Max = 0.35,
        Rounding = 2,
        Compact = true,
        Suffix = " s",
        Callback = function(v) S.lockOn.predictionSec = v end,
    })
    depLockPred:SetupDependencies({ { tglLockPred, true } })

    bindMulti(lockRight, "FBLockVisuals", {
        Text = "Target Indicators",
        Values = { "Target Highlight", "Info Reticle", "Tracer Line", "FOV Circle" },
        Default = { "Target Highlight", "Info Reticle", "Tracer Line" },
    }, function(m)
        S.lockOn.showHighlight = m["Target Highlight"] == true
        S.lockOn.showBillboard = m["Info Reticle"] == true
        S.lockOn.showTracer = m["Tracer Line"] == true
        S.lockOn.showFovCircle = m["FOV Circle"] == true
        if S._lockOn and S._lockOn.updateVisuals then S._lockOn.updateVisuals() end
    end)

    -- ========================================================================
    -- 6. HAKI & STATS
    -- ========================================================================
    local hakiLeft = hakiTab:AddGroupbox({ Side = "Left", Name = "Haki Automation", IconName = "flame" })
    hakiLeft:AddToggle("FBAutoHaki", {
        Text = "Auto Haki (Buso + Ken)",
        Default = false,
        Callback = function(v)
            S.haki.autoBuso = v
            S.haki.autoKen = v
        end,
    })
    hakiLeft:AddToggle("FBAutoEmission", {
        Text = "Auto Buso Emission",
        Default = false,
        Tooltip = "Automatically triggers M2 Armament Emission on heavy and M1 swings.",
        Callback = function(v) S.haki.autoEmission = v end,
    })
    hakiLeft:AddToggle("FBAutoConq", {
        Text = "Auto Conqueror Burst",
        Default = false,
        Callback = function(v) S.haki.autoConqueror = v end,
    })

    local tglObsOrb = hakiLeft:AddToggle("FBAutoObsTrial", {
        Text = "Auto Observation Trial",
        Default = false,
        Tooltip = "Solves Observation React Orb minigames and Observation Trial spot-dodges automatically.",
        Callback = function(v) S.haki.autoObsTrial = v end,
    })
    local depObsOrb = hakiLeft:AddDependencyBox()
    depObsOrb:AddSlider("FBObsLeadMs", {
        Text = "Orb Timing Lead",
        Default = 130,
        Min = 20,
        Max = 300,
        Rounding = 0,
        Compact = true,
        Suffix = " ms",
        Callback = function(v) S.haki.obsLeadMs = v end,
    })
    depObsOrb:SetupDependencies({ { tglObsOrb, true } })

    hakiLeft:AddDivider("Conqueror Mastery Farm")
    S._factionUI.conqFarmStatus = hakiLeft:AddLabel({ Text = "Conq Farm: Idle", DoesWrap = true, Size = 12 })

    local tglConqFarm = hakiLeft:AddToggle("FBAutoConqFarm", {
        Text = "Auto Conqueror Mob Farm",
        Default = false,
        Tooltip = "Pulls nearby mobs together, hovers safely above (+8 studs), charges Conqueror for 1.5s & releases.",
        Callback = function(v)
            S.haki.autoConqFarm = v
            if not v and S._conqFarm and S._conqFarm.stop then
                pcall(S._conqFarm.stop)
            end
        end,
    })
    local depConqFarm = hakiLeft:AddDependencyBox()
    depConqFarm:AddSlider("FBConqMinMobs", {
        Text = "Minimum Mobs To Gather",
        Default = 4,
        Min = 1,
        Max = 8,
        Rounding = 0,
        Compact = true,
        Callback = function(v) S.haki.conqMinMobs = v end,
    })
    depConqFarm:AddSlider("FBConqChargeSec", {
        Text = "Charge Duration",
        Default = 1.5,
        Min = 0.4,
        Max = 3.5,
        Rounding = 1,
        Compact = true,
        Suffix = " s",
        Callback = function(v) S.haki.conqChargeSec = v end,
    })
    depConqFarm:AddSlider("FBConqHoverHeight", {
        Text = "Hover Height",
        Default = 8,
        Min = 5,
        Max = 14,
        Rounding = 0,
        Compact = true,
        Suffix = " studs",
        Callback = function(v) S.haki.conqHoverHeight = v end,
    })
    depConqFarm:SetupDependencies({ { tglConqFarm, true } })

    local statRight = hakiTab:AddGroupbox({ Side = "Right", Name = "Stats & Mastery", IconName = "bar-chart-2" })
    local tglAutoStats = statRight:AddToggle("FBAutoStats", {
        Text = "Auto Assign Stat Points",
        Default = false,
        Callback = function(v) S.haki.autoStats = v end,
    })
    local depAutoStats = statRight:AddDependencyBox()
    depAutoStats:AddDropdown("FBStatTarget", {
        Text = "Target Stat",
        Values = { "Strength", "Vitality", "Will" },
        Default = "Strength",
        Callback = function(v) S.haki.statTarget = v end,
    })
    depAutoStats:SetupDependencies({ { tglAutoStats, true } })

    statRight:AddDivider("Haki Progression")
    local lblHakiTab = statRight:AddLabel({ Text = fmtBadge("Haki", "Loading..."), DoesWrap = true, Size = 13 })
    S._factionUI.hakiGateTab = statRight:AddLabel({ Text = fmtBadge("Gate", "-"), DoesWrap = true, Size = 12 })

    statRight:AddToggle("FBHakiTrialHud", {
        Text = "Floating Haki Trial HUD",
        Default = false,
        Tooltip = "Draggable overlay displaying Advanced Buso/Ken clears, trial cooldowns & active trial prompts.",
        Callback = function(v)
            S.haki.trialHud = v
            S._hakiHud.update()
        end,
    })
    statRight:AddButton("Reset Haki HUD Position", function()
        S._hakiHud.resetPos()
        library:Notify("Haki HUD position reset", 2)
    end)

    -- ========================================================================
    -- 7. WORLD & TELEPORTS (CHEST/FRUIT SWEEP, DEALER, NOTIFIER & TELEPORTS)
    -- ========================================================================
    local worldLeftTabs = worldTab:AddTabbox({ Side = "Left" })
    local lootSub = worldLeftTabs:AddTab("Chest & Fruit", "gem")
    local dealerSub = worldLeftTabs:AddTab("Fruit & Dealer", "bell-ring")

    local lblLootLive = lootSub:AddLabel({ Text = fmtBadge("Sweep", "Idle", "0 Chests"), DoesWrap = false, Size = 13 })
    lootSub:AddToggle("FBAutoHopLoot", {
        Text = "Auto Chest & Fruit Sweep",
        Default = false,
        Callback = function(v)
            S.world.autoHopLoot = v
            if not v and not S.outpost.enabled then
                releaseUnderHoldSafely(hopSavedReturnCF)
                hopSavedReturnCF = nil
                S.world.hopStatus = "Idle"
            end
            syncWindowStatus()
        end,
    })
    lootSub:AddToggle("FBInstaLoot", {
        Text = "Instant Claim Opened Chests",
        Default = false,
        Tooltip = "Automatically claims all loot and closes the chest modal when opening chests manually.",
        Callback = function(v) S.world.instaLootOpened = v end,
    })
    lootSub:AddDropdown("FBLootMode", {
        Text = "Sweep Target",
        Values = { "Chests + Fruits", "Chests Only", "Fruits Only" },
        Default = "Chests + Fruits",
        Callback = function(v)
            S.world.includeChests = (v == "Chests + Fruits" or v == "Chests Only")
            S.world.includeFruits = (v == "Chests + Fruits" or v == "Fruits Only")
            S.world.includeFinds = false
        end,
    })
    lootSub:AddDropdown("FBChestRarity", {
        Text = "Minimum Chest Rarity",
        Values = { "All", "Rare+", "Epic+", "Mythic+", "Legendary Only" },
        Default = "All",
        Callback = function(v) S.world.chestMinRarity = v end,
    })
    lootSub:AddSlider("FBUnderDepth", {
        Text = "Stealth Underground Depth",
        Default = 3.2,
        Min = 2.2,
        Max = 4.2,
        Rounding = 1,
        Compact = true,
        Suffix = " studs",
        Callback = function(v) S.world.underDepth = v end,
    })
    lootSub:AddToggle("FBEmptyHop", {
        Text = "Server Hop When Empty",
        Default = false,
        Callback = function(v) S.world.autoHopServerEmpty = v end,
    })
    lootSub:AddButton("Sweep All Islands Once", function()
        task.spawn(API.RunFullIslandSweep)
    end)

    -- Sub-tab: Devil Fruit Notifier & Fruit Dealer
    local lblFruitNotif = dealerSub:AddLabel({ Text = fmtBadge("Notifier", "Watching", "0 Found"), DoesWrap = false, Size = 13 })
    dealerSub:AddToggle("FBFruitNotifier", {
        Text = "Devil Fruit Notifier",
        Default = true,
        Tooltip = "Detects spawned Devil Fruits immediately across WorldFruits, Find Events & server alerts.",
        Callback = function(v)
            S.fruitNotifier.enabled = v
            if not v and S._fruitNotifier and S._fruitNotifier.destroy then
                S._fruitNotifier.destroy()
            end
        end,
    })
    bindMulti(dealerSub, "FBFruitNotifOpts", {
        Text = "Notifier Behavior",
        Values = { "Sound Chime", "Floating Alert Banner", "Auto Collect Fruit" },
        Default = { "Sound Chime", "Floating Alert Banner" },
    }, function(m)
        S.fruitNotifier.soundAlert = m["Sound Chime"] == true
        local banner = m["Floating Alert Banner"] == true
        S.fruitNotifier.hudBanner = banner
        if not banner and S._fruitNotifier and S._fruitNotifier.destroy then
            S._fruitNotifier.destroy()
        end
        S.fruitNotifier.autoCollect = m["Auto Collect Fruit"] == true
    end)
    dealerSub:AddButton("TP Last Fruit", function()
        if not (S._fruitNotifier and S._fruitNotifier.tpLast and S._fruitNotifier.tpLast()) then
            library:Notify("No Devil Fruit detected yet", 2)
        end
    end):AddButton("Grab Last Fruit", function()
        task.spawn(function()
            if not (S._fruitNotifier and S._fruitNotifier.grabLast and S._fruitNotifier.grabLast()) then
                library:Notify("No Devil Fruit detected yet", 2)
            end
        end)
    end)
    dealerSub:AddButton("Test Alert Banner", function()
        if S._fruitNotifier and S._fruitNotifier.testBanner then
            S._fruitNotifier.testBanner()
        end
    end)

    dealerSub:AddDivider("Dorran Pith · Fruit Dealer")
    local lblDealer = dealerSub:AddLabel({ Text = fmtBadge("Dealer", "Scanning..."), DoesWrap = true, Size = 12 })
    dealerSub:AddToggle("FBDealerAlert", {
        Text = "Stock Alert",
        Default = false,
        Callback = function(v) S.world.dealerAlert = v end,
    })
    dealerSub:AddToggle("FBDealerBuy", {
        Text = "Auto Buy Wanted Fruit",
        Default = false,
        Callback = function(v) S.world.dealerAutoBuy = v end,
    })
    dealerSub:AddDropdown("FBDealerFruit", {
        Text = "Wanted Fruit",
        Values = {
            "Any Mythic/Legendary",
            "Tremor Fruit",
            "Light Fruit",
            "Surgeon Fruit",
            "Flame Fruit",
            "Ice Fruit",
            "String Fruit",
            "Barrier Fruit",
            "Bomb Fruit",
        },
        Default = "Any Mythic/Legendary",
        Callback = function(v) S.world.dealerWantedFruit = v end,
    })
    dealerSub:AddButton("Find Fruit Dealer", function()
        task.spawn(findAndTPToFruitDealer)
    end):AddButton("Open Dealer Shop", function()
        pcall(function()
            local sm = require(LocalPlayer.PlayerGui.MainGui.Store)
            if sm and type(sm.Open) == "function" then sm.Open("FruitDealer") end
        end)
    end)

    -- Right: World Teleports
    local tpRight = worldTab:AddGroupbox({ Side = "Right", Name = "World Navigation", IconName = "map-pin" })
    local selectedFT = getFastTravelDests()[1]
    tpRight:AddDropdown("FBFTDest", {
        Text = "Fast Travel Point",
        Values = getFastTravelDests(),
        Default = 1,
        Callback = function(v) selectedFT = v end,
    })
    tpRight:AddButton("Use Fast Travel", function()
        local ft = Remotes:FindFirstChild("FastTravel")
        if ft and selectedFT then
            ft:FireServer(selectedFT)
            library:Notify("Fast Travel · " .. tostring(selectedFT), 2.5)
        end
    end)

    local regions = getRegionList()
    local selectedRegion = regions[1] or "Goa Kingdom"
    tpRight:AddDropdown("FBRegion", {
        Text = "Island Destination",
        Values = regions,
        Default = 1,
        Searchable = true,
        Callback = function(v) selectedRegion = v end,
    })
    tpRight:AddButton("Teleport To Island", function()
        local pos = getRegionPosition(selectedRegion)
        if pos then
            moveToCFrame(CFrame.new(pos + Vector3.new(0, 14, 0)), true)
            library:Notify("Teleported to " .. selectedRegion, 2)
        end
    end)

    local npcList = getQuestNPCList()
    local selectedNPC = npcList[1]
    tpRight:AddDropdown("FBQuestNPC", {
        Text = "Quest / Town NPC",
        Values = npcList,
        Default = 1,
        Searchable = true,
        Callback = function(v) selectedNPC = v end,
    })
    tpRight:AddButton("Teleport To NPC", function()
        local npc = findQuestNPC(selectedNPC)
        local pos = npc and getModelPosition(npc)
        if pos then
            moveToCFrame(CFrame.new(pos + Vector3.new(0, 3, 4)), true)
            library:Notify("Teleported to " .. tostring(npc.Name), 2)
        else
            library:Notify("NPC not streamed in — teleport to its island first", 2.5)
        end
    end)

    tpRight:AddDivider("Haki Masters & Key Spots")
    tpRight:AddButton("Genryu (Buso)", function()
        local pos = resolveHakiTrainerPos("Armament Island", "Base Armament", Vector3.new(-4838, 422, 11294))
        tpToCFrame(CFrame.new(pos + Vector3.new(0, 3, 4)), true)
        library:Notify("Teleported to Genryu", 2)
    end):AddButton("Kurogane (Adv Buso)", function()
        local pos = resolveHakiTrainerPos("Armament Island", "Advanced Armament", Vector3.new(-4330, 562, 11721))
        tpToCFrame(CFrame.new(pos + Vector3.new(0, 3, 4)), true)
        library:Notify("Teleported to Kurogane", 2)
    end)
    tpRight:AddButton("Mei (Ken)", function()
        local pos = resolveHakiTrainerPos("Observation Island", "Base Observation", Vector3.new(1186, 601, 8983))
        tpToCFrame(CFrame.new(pos + Vector3.new(0, 3, 4)), true)
        library:Notify("Teleported to Mei", 2)
    end):AddButton("Sayuri (Adv Ken)", function()
        local pos = resolveHakiTrainerPos("Observation Island", "Advanced Observation", Vector3.new(6184, 1181, 5818))
        tpToCFrame(CFrame.new(pos + Vector3.new(0, 3, 4)), true)
        library:Notify("Teleported to Sayuri", 2)
    end)
    tpRight:AddButton("Daigo (Conq)", function()
        local pos = resolveHakiTrainerPos("Goa Kingdom", "Base Conqueror", Vector3.new(-1796, 323, 51))
        tpToCFrame(CFrame.new(pos + Vector3.new(pos and 0 or 0, 3, 4)), true)
        library:Notify("Teleported to Daigo", 2)
    end):AddButton("Adv Conqueror", function()
        local pos = resolveHakiTrainerPos("Goa Kingdom", "Advanced Conqueror", Vector3.new(-2358, 275, -902))
        tpToCFrame(CFrame.new(pos + Vector3.new(0, 3, 4)), true)
        library:Notify("Teleported to Advanced Conqueror", 2)
    end)

    -- ========================================================================
    -- 8. ESP & VISUALS
    -- ========================================================================
    local espLeft = espTab:AddGroupbox({ Side = "Left", Name = "Drawing ESP", IconName = "scan-eye" })
    bindMulti(espLeft, "FBESPTargets", {
        Text = "ESP Categories",
        Values = { "Players", "Far Players", "Mobs & Bosses", "Chests", "Fruits", "NPCs" },
        Default = { "Players", "Far Players" },
        Tooltip = "Far Players tracks unstreamed players across islands with estimated distance & island name.",
    }, function(m)
        S.esp.players = m["Players"] == true
        S.esp.playersFar = m["Far Players"] == true
        S.esp.mobs = m["Mobs & Bosses"] == true
        S.esp.chests = m["Chests"] == true
        S.esp.fruits = m["Fruits"] == true
        S.esp.npcs = m["NPCs"] == true
    end)

    bindMulti(espLeft, "FBESPStyle", {
        Text = "ESP Elements",
        Values = { "2D Boxes", "Health Bars", "Player Chams", "Style & Posture", "Chest Contents", "Tracers" },
        Default = { "2D Boxes", "Health Bars", "Player Chams", "Style & Posture", "Chest Contents" },
    }, function(m)
        S.esp.boxes = m["2D Boxes"] == true
        S.esp.healthBar = m["Health Bars"] == true
        S.esp.playerChams = m["Player Chams"] == true
        S.esp.advancedPlayers = m["Style & Posture"] == true
        S.esp.chestItems = m["Chest Contents"] == true
        S.esp.tracers = m["Tracers"] == true
    end)

    espLeft:AddSlider("FBESPMaxDist", {
        Text = "Max Render Distance",
        Default = 15000,
        Min = 500,
        Max = 15000,
        Rounding = 0,
        Compact = true,
        Suffix = " studs",
        Callback = function(v) S.esp.maxDistance = v end,
    })

    local visRight = espTab:AddGroupbox({ Side = "Right", Name = "Camera, Lighting & Radar", IconName = "sun" })
    bindMulti(visRight, "FBVisualMods", {
        Text = "Visual Tweaks",
        Values = { "Full Bright", "No Screen Shake", "Infinite Zoom", "Hide Own Name" },
        Default = {},
    }, function(m)
        local fb = m["Full Bright"] == true
        if S.esp.fullBright ~= fb then
            S.esp.fullBright = fb
            setFullBrightState(fb)
        end
        S.movement.noScreenShake = m["No Screen Shake"] == true
        S.movement.infZoom = m["Infinite Zoom"] == true
        S.esp.nameSpoof = m["Hide Own Name"] == true
    end)

    local tglCustomFov = visRight:AddToggle("FBCustomFov", {
        Text = "Custom Camera FOV",
        Default = false,
        Callback = function(v) S.esp.customFov = v end,
    })
    local depCustomFov = visRight:AddDependencyBox()
    depCustomFov:AddSlider("FBFovVal", {
        Text = "Field of View",
        Default = 70,
        Min = 40,
        Max = 120,
        Rounding = 0,
        Compact = true,
        Suffix = "°",
        Callback = function(v) S.esp.fovValue = v end,
    })
    depCustomFov:SetupDependencies({ { tglCustomFov, true } })

    visRight:AddDivider("Player Radar")
    local tglRadar = visRight:AddToggle("FBPlayerRadar", {
        Text = "Floating Player Radar",
        Default = false,
        Tooltip = "Draggable proximity list showing nearest players, levels, distance & elevation.",
        Callback = function(v)
            S.esp.playerRadar = v
            S._radar.update()
        end,
    })
    local depRadar = visRight:AddDependencyBox()
    depRadar:AddToggle("FBRadarLiveOnly", {
        Text = "Streamed Players Only",
        Default = true,
        Callback = function(v)
            S.esp.radarLiveOnly = v
            S._radar.update()
        end,
    })
    depRadar:AddSlider("FBRadarRows", {
        Text = "Visible Rows",
        Default = 5,
        Min = 3,
        Max = 10,
        Rounding = 0,
        Compact = true,
        Callback = function(v) S.esp.radarMaxRows = v end,
    })
    depRadar:AddSlider("FBRadarRange", {
        Text = "Radar Radius",
        Default = 15000,
        Min = 100,
        Max = 15000,
        Rounding = 0,
        Compact = true,
        Suffix = " studs",
        Callback = function(v) S.esp.radarMaxRange = v end,
    })
    depRadar:AddButton("Reset Radar Position", function()
        S._radar.resetPos()
        library:Notify("Radar position reset", 2)
    end)
    depRadar:SetupDependencies({ { tglRadar, true } })

    -- ========================================================================
    -- 9. PLAYER & SAFETY (MOVEMENT, SURVIVAL, PROTECTION & WEBHOOKS)
    -- ========================================================================
    local moveLeft = playerTab:AddGroupbox({ Side = "Left", Name = "Movement & Survival", IconName = "wind" })

    local tglWalk = moveLeft:AddToggle("FBWalkSpeedOn", {
        Text = "Walk Speed Override",
        Default = false,
        Callback = function(v)
            S.movement.walkSpeedEnabled = v
            if not v then
                local c = getChar()
                local h = getHum(c)
                if c and h then h.WalkSpeed = tonumber(c:GetAttribute("BaseWalkSpeed")) or 16 end
            end
        end,
    })
    local depWalk = moveLeft:AddDependencyBox()
    depWalk:AddSlider("FBWalkSpeed", {
        Text = "Walk Speed",
        Default = 32,
        Min = 16,
        Max = 150,
        Rounding = 0,
        Compact = true,
        Callback = function(v) S.movement.walkSpeed = v end,
    })
    depWalk:SetupDependencies({ { tglWalk, true } })

    local tglJump = moveLeft:AddToggle("FBJumpOn", {
        Text = "Jump Height Override",
        Default = false,
        Callback = function(v)
            S.movement.jumpHeightEnabled = v
            if not v then
                local c = getChar()
                local h = getHum(c)
                if c and h then h.JumpHeight = tonumber(c:GetAttribute("BaseJumpHeight")) or 7.2 end
            end
        end,
    })
    local depJump = moveLeft:AddDependencyBox()
    depJump:AddSlider("FBJumpHeight", {
        Text = "Jump Height",
        Default = 14,
        Min = 7,
        Max = 60,
        Rounding = 0,
        Compact = true,
        Callback = function(v) S.movement.jumpHeight = v end,
    })
    depJump:SetupDependencies({ { tglJump, true } })

    local tglFly = moveLeft:AddToggle("FBFly", {
        Text = "Flight Mode",
        Default = false,
        Callback = function(v) S.movement.flyEnabled = v end,
    })
    tglFly:AddKeyPicker("FBFlyKey", {
        Default = "None",
        Mode = "Toggle",
        SyncToggleState = true,
        Text = "Flight Mode",
    })
    local depFly = moveLeft:AddDependencyBox()
    depFly:AddSlider("FBFlySpeed", {
        Text = "Flight Speed",
        Default = 200,
        Min = 20,
        Max = 250,
        Rounding = 0,
        Compact = true,
        Suffix = " studs/s",
        Callback = function(v) S.movement.flySpeed = v end,
    })
    depFly:SetupDependencies({ { tglFly, true } })

    bindMulti(moveLeft, "FBMobilityMods", {
        Text = "Mobility Perks",
        Values = { "Noclip", "Infinite Geppo", "No Dash Cooldown" },
        Default = {},
    }, function(m)
        local nc = m["Noclip"] == true
        local wasNc = S.movement.noclip
        S.movement.noclip = nc
        if wasNc and not nc then restoreCollisions() end
        S.movement.infGeppo = m["Infinite Geppo"] == true
        S.movement.noDashCooldown = m["No Dash Cooldown"] == true
    end)

    bindMulti(moveLeft, "FBSurvivalMods", {
        Text = "Survival & QoL",
        Values = { "No Fall Damage", "No Water Slow", "Oxygen Guard", "Anti-Burn Roll", "Instant Prompts", "Auto Eat Food", "TP Back On Death" },
        Default = {},
        Tooltip = "Anti-Burn auto-rolls to extinguish Burn/Azure/Asura flames; Oxygen Guard prevents drowning.",
    }, function(m)
        local nf = m["No Fall Damage"] == true
        S.movement.noFallDamage = nf
        if nf then installNoFallHook() end
        S.movement.noSlow = m["No Water Slow"] == true
        S.movement.oxygenGuard = m["Oxygen Guard"] == true
        S.movement.antiBurn = m["Anti-Burn Roll"] == true
        local ip = m["Instant Prompts"] == true
        if S.movement.instantPrompts ~= ip then
            S.movement.instantPrompts = ip
            refreshAllPrompts()
        end
        S.movement.autoEat = m["Auto Eat Food"] == true
        S.movement.tpBackOnDeath = m["TP Back On Death"] == true
    end)

    moveLeft:AddToggle("FBClickTP", {
        Text = "Click Teleport (Ctrl + LMB)",
        Default = false,
        Callback = function(v) S.movement.clickTP = v end,
    })
    moveLeft:AddSlider("FBTweenSpeed", {
        Text = "Glide Travel Speed",
        Default = 180,
        Min = 40,
        Max = 400,
        Rounding = 0,
        Compact = true,
        Suffix = " studs/s",
        Callback = function(v) S.movement.tweenSpeed = v end,
    })
    moveLeft:AddSlider("FBTPThreshold", {
        Text = "Snap-To-Glide Threshold",
        Default = 60,
        Min = 20,
        Max = 300,
        Rounding = 0,
        Compact = true,
        Suffix = " studs",
        Tooltip = "Short hops within this distance use smooth glide; longer travel uses sky-arc routing.",
        Callback = function(v) S.movement.tpThreshold = v end,
    })

    local safeRight = playerTab:AddGroupbox({ Side = "Right", Name = "Protection, Server & Webhook", IconName = "shield-alert" })
    safeRight:AddToggle("FBStaffDetect", {
        Text = "Staff Detection",
        Default = true,
        Callback = function(v) S.safety.staffDetect = v end,
    })
    safeRight:AddDropdown("FBStaffAction", {
        Text = "On Staff Detected",
        Values = { "Notify Only", "Notify + Stop", "Notify + Hop" },
        Default = "Notify + Stop",
        Callback = function(v) S.safety.staffAction = v end,
    })

    local tglPlrGuard = safeRight:AddToggle("FBPlayerGuard", {
        Text = "Pause Farming Near Players",
        Default = true,
        Tooltip = "Temporarily pauses blatant farming features when another player enters your safe radius, and auto-resumes once clear.",
        Callback = function(v) S.safety.playerGuard = v end,
    })
    local depPlrGuard = safeRight:AddDependencyBox()
    depPlrGuard:AddSlider("FBPlayerGuardDist", {
        Text = "Safe Pause Radius",
        Default = 300,
        Min = 50,
        Max = 1000,
        Rounding = 0,
        Compact = true,
        Suffix = " studs",
        Callback = function(v) S.safety.playerGuardDist = v end,
    })
    depPlrGuard:SetupDependencies({ { tglPlrGuard, true } })

    local tglRetreat = safeRight:AddToggle("FBNearbyRetreat", {
        Text = "Evade Approaching Players",
        Default = false,
        Callback = function(v) S.safety.nearbyRetreat = v end,
    })
    local depRetreat = safeRight:AddDependencyBox()
    depRetreat:AddSlider("FBNearbyRange", {
        Text = "Retreat Trigger Distance",
        Default = 90,
        Min = 25,
        Max = 250,
        Rounding = 0,
        Compact = true,
        Suffix = " studs",
        Callback = function(v) S.safety.nearbyRange = v end,
    })
    depRetreat:SetupDependencies({ { tglRetreat, true } })

    safeRight:AddToggle("FBAntiAFK", {
        Text = "Anti-AFK",
        Default = true,
        Callback = function(v) S.safety.antiAFK = v end,
    })

    safeRight:AddDivider("Server & Discord Webhook")
    safeRight:AddButton("Server Hop", function()
        library:Notify("Searching for open server...", 2)
        task.spawn(function()
            local ok, msg = hopToPublicServer()
            if not ok then library:Notify("Server Hop failed: " .. tostring(msg), 3) end
        end)
    end):AddButton({
        Text = "Rejoin Server",
        DoubleClick = true,
        Func = function()
            TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, LocalPlayer)
        end,
    })

    safeRight:AddInput("FBWebhookUrl", {
        Text = "Webhook URL",
        Placeholder = "https://discord.com/api/webhooks/...",
        ClearTextOnFocus = false,
        Finished = true,
        Callback = function(v) S.safety.webhookUrl = v end,
    })
    bindMulti(safeRight, "FBWebhookEvents", {
        Text = "Webhook Notifications",
        Values = { "World Fruits", "Mythic Chests", "Fruit Dealer" },
        Default = { "World Fruits", "Mythic Chests", "Fruit Dealer" },
    }, function(m)
        S.safety.webhookFruits = m["World Fruits"] == true
        S.safety.webhookChests = m["Mythic Chests"] == true
        S.safety.webhookDealer = m["Fruit Dealer"] == true
    end)

    -- ========================================================================
    -- 10. SETTINGS (CONFIG + THEME + CODES + ACCOUNT SUMMARY)
    -- ========================================================================
    local sysBox = settingsTab:AddGroupbox({ Side = "Right", Name = "Theme, Utilities & Account", IconName = "palette" })
    sysBox:AddDropdown("FBUITheme", {
        Text = "Color Theme",
        Values = UI_THEME_ORDER,
        Default = S.uiPrefs.theme,
        Callback = function(v) applyTheme(v) end,
    })
    local codeInput = ""
    sysBox:AddInput("FBCodeInput", {
        Text = "Promo Code",
        Placeholder = "Enter code...",
        ClearTextOnFocus = false,
        Callback = function(v) codeInput = v end,
    })
    sysBox:AddButton("Redeem Code", function()
        local rc = Remotes:FindFirstChild("RedeemCode")
        if rc and codeInput ~= "" then
            local ok, res = pcall(function() return rc:InvokeServer(codeInput) end)
            library:Notify(ok and ("Code: " .. tostring(res)) or ("Failed: " .. tostring(res)), 3)
        end
    end):AddButton("Boost FPS", function()
        for _, v in ipairs(Workspace:GetDescendants()) do
            if v:IsA("ParticleEmitter") or v:IsA("Trail") then v.Enabled = false end
        end
        library:Notify("World particles disabled", 2.5)
    end)
    sysBox:AddButton({ Text = "Unload Hub", Risky = true, DoubleClick = true, Func = API.Unload })

    sysBox:AddDivider("Account Overview")
    local lblAcct = sysBox:AddLabel({ Text = fmtBadge("Account", "-"), DoesWrap = true, Size = 13 })
    local lblStats = sysBox:AddLabel({ Text = fmtBadge("Session", "0 Parries · 0 Chests · 0 Fish"), DoesWrap = true, Size = 12 })

    -- Auto-refresh mob & boss dropdowns silently
    spawnLoop("AutoListRefresh", function()
        task.wait(6)
        pcall(function()
            mobDrop:SetValues(getAvailableMobTypes())
            bossDrop:SetValues(getAvailableBosses())
        end)
    end)

    -- Streamlined RichText Telemetry (9 focused badges instead of 25 duplicate labels)
    spawnLoop("LiveTelemetry", function()
        local sd = getServerData()
        local hp = sd.HakiUnlockProgression or {}
        local arm = hp.Armament or {}
        local obs = hp.Observation or {}
        local conq = hp.Conqueror or {}
        local armAdv = hp.Advancement and hp.Advancement.Armament or {}
        local obsAdv = hp.Advancement and hp.Advancement.Observation or {}
        local statusLine = getActiveStatusLine()
        local ft = S._faction.getTelemetry()

        local hakiSummary = string.format(
            "Buso %s (%d/3) · Ken %s (%d/3) · Conq %s",
            arm.Unlocked and "On" or "Off", tonumber(armAdv.Clears) or 0,
            obs.Unlocked and "On" or "Off", tonumber(obsAdv.Clears) or 0,
            conq.Unlocked and "On" or "Off"
        )

        pcall(function()
            if S._factionUI.header then
                S._factionUI.header:SetText(fmtBadge("Mode", ft.mode, escRich(ft.headerLine)))
            end
            if S._factionUI.prog then
                S._factionUI.prog:SetText(escRich(ft.progressLine))
            end
            if S._factionUI.commStatus then
                S._factionUI.commStatus:SetText(fmtBadge("Commissions", S.faction.repeatableStatus, tostring(tonumber(S.faction.repeatableClaimed) or 0) .. " Claimed"))
            end
            if S._factionUI.instaKillStatus and S._instaKill then
                S._factionUI.instaKillStatus:SetText(fmtBadge(
                    "InstaKill",
                    tostring(S._instaKill.status),
                    string.format("%d/%d Owned · %d Kills", S._instaKill.ownedNearby or 0, S._instaKill.totalNearby or 0, S._instaKill.kills or 0)
                ))
            end
            if S._lockOn and S._lockOn.updateStatus then
                S._lockOn.updateStatus()
            end

            lblAutoLive:SetText(fmtBadge("Status", statusLine, ft.mode))
            lblIslandBoss:SetText(fmtBadge("Route", S.islandBoss.status, string.format("%d Kills · %d Chests", S.islandBoss.killed or 0, S.islandBoss.chestsLooted or 0)))

            local qTitle = (S.story.currentQuest and S.story.currentQuest ~= "" and S.story.currentQuest ~= "-") and S.story.currentQuest or (S.outpost.enabled and ("Outpost · " .. tostring(S.outpost.status)) or "Idle")
            lblStoryLive:SetText(fmtBadge("Quest", qTitle, string.format("%s · %d Done", tostring(S.story.currentTask or "-"), S.story.completedCount or 0)))

            lblShipLive:SetText(fmtBadge("Ship", S.ship.status, string.format("%d Cycles · %d Chests", S.ship.cycles or 0, S.ship.chestsLooted or 0)))
            lblFishLive:SetText(fmtBadge("Fishing", S.fish.status, string.format("%d Caught · Angler %s", S.fish.caught or 0, tostring(LocalPlayer:GetAttribute("AnglerLevel") or "-"))))
            lblLootLive:SetText(fmtBadge("Sweep", S.world.hopStatus, string.format("%d Chests · %d Fruits", S.world.chestsLooted or 0, S.world.fruitsCollected or 0)))
            lblDealer:SetText(fmtBadge("Stock", S.world.dealerStatus))
            lblFruitNotif:SetText(fmtBadge("Notifier", S.fruitNotifier.status, tostring(S.fruitNotifier.detectedCount or 0) .. " Found"))

            lblHakiTab:SetText(fmtBadge("Mastery", hakiSummary))
            if S._factionUI.hakiGateTab then
                S._factionUI.hakiGateTab:SetText(fmtBadge("Gate", ft.hakiGateLine))
            end

            lblAcct:SetText(fmtBadge(
                LocalPlayer.Name,
                "Lv " .. tostring(sd.Level or "-"),
                string.format("%s · Beli %s · SP %s", ft.mode, tostring(sd.Beli or "-"), tostring(sd.SP or 0))
            ))
            lblStats:SetText(fmtBadge(
                "Session",
                string.format("%d Parries", S.parry.parryCount or 0),
                string.format("%d Chests · %d Fish", S.world.chestsLooted or 0, S.fish.caught or 0)
            ))

            if window.ReportScriptHeartbeat then
                window:ReportScriptHeartbeat(statusLine ~= "Idle" and statusLine or ("Ready · " .. ft.mode))
            end
            if window.SetFooterRight then
                local statsSvc = game:GetService("Stats")
                local pingItem = statsSvc and statsSvc.Network and statsSvc.Network.ServerStatsItem and statsSvc.Network.ServerStatsItem["Data Ping"]
                local ping = pingItem and math.floor(pingItem:GetValue()) or 0
                window:SetFooterRight(string.format("%s · v%s · %d ms", ft.mode, S.version, ping))
            end
        end)
        task.wait(1.0)
    end)

    if managerLoader then
        local okMgr, SaveManager = pcall(managerLoader)
        if okMgr and type(SaveManager) == "table" then
            local okSetup, errSetup = pcall(function()
                if type(makefolder) == "function" and type(isfolder) == "function" then
                    for _, dir in ipairs({ "BeverlyHub", "BeverlyHub/FourBlues" }) do
                        if not isfolder(dir) then pcall(makefolder, dir) end
                    end
                end
                local folder = "BeverlyHub/FourBlues/" .. string.format("%.0f", game.PlaceId)
                SaveManager:SetLibrary(library)
                SaveManager:IgnoreThemeSettings()
                SaveManager:SetIgnoreIndexes({
                    "FBUITheme",
                    "FBAutoFarm",
                    "FBAutoBoss",
                    "FBAutoIslandBoss",
                    "FBAutoStory",
                    "FBAutoMission",
                    "FBAutoOutpost",
                    "FBAutoShipFarm",
                    "FBAutoHopLoot",
                    "FBAutoFish",
                    "FBAutoObsTrial",
                    "FBLockOn",
                    "FBMarineAutoArrest",
                    "FBMarineAutoRepeatable",
                })
                SaveManager:SetFolder(folder)
                local cfgProxy = setmetatable({
                    AddGroupbox = function(_, opts)
                        local copy = table.clone(opts)
                        copy.Side = "Left"
                        return settingsTab:AddGroupbox(copy)
                    end,
                }, { __index = settingsTab })
                SaveManager:BuildConfigSection(cfgProxy)
                pcall(function() SaveManager:LoadAutoloadConfig() end)
                S.saveManager = SaveManager
            end)
            if not okSetup then
                warn("[BeverlyHub FourBlues] SaveManager setup warning: " .. tostring(errSetup))
            end
        end
    end

    if not library.Toggled and type(window.Toggle) == "function" then
        pcall(window.Toggle, window, true)
    end
    library:Notify("Beverly Hub v" .. S.version .. " loaded", 3.5)
    return true
end

local okUI, errUI = xpcall(buildUI, debug.traceback)
if not okUI then
    warn("[BeverlyHub FourBlues] UI build failed: " .. tostring(errUI))
end
