-- Beverly Hub | THE FOUR BLUES v2.2.0
-- Built with BeverlyLIB + SaveManager (aligned with Growblox architecture)
-- Dual Faction Mode: Pirate & Marine (Auto-Detect + Manual Override)

local E = getgenv()
local executorIdentity = type(getthreadidentity) == "function" and getthreadidentity() or 8
local function restoreExecutorContext()
    if type(setthreadidentity) == "function" then
        pcall(setthreadidentity, executorIdentity)
    end
end

assert(
    game.GameId == 5914507672 or game.PlaceId == 18602137041 or game.PlaceId == 17288077662,
    "THE FOUR BLUES client required"
)

-- Retire any previous running instance cleanly
E.FourBluesLoadEpoch = (E.FourBluesLoadEpoch or 0) + 1
local loadEpoch = E.FourBluesLoadEpoch

if type(E.FourBluesHub) == "table" and type(E.FourBluesHub.Unload) == "function" then
    pcall(E.FourBluesHub.Unload)
    restoreExecutorContext()
end

-- Services
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local CollectionService = game:GetService("CollectionService")
local TeleportService = game:GetService("TeleportService")
local VirtualUser = game:GetService("VirtualUser")
local Lighting = game:GetService("Lighting")
local Workspace = game:GetService("Workspace")

local LocalPlayer = Players.LocalPlayer

-- Remote dependency loader
local function remoteChunk(url, label)
    E.FourBluesDependencyCache = E.FourBluesDependencyCache or {}
    local cache = E.FourBluesDependencyCache
    local last
    for attempt = 1, 3 do
        local ok, body = pcall(function()
            return game:HttpGet(url)
        end)
        if ok and type(body) == "string" and #body > 0 then
            local fn, err = loadstring(body)
            if fn then
                cache[label] = body
                return fn
            end
            last = err
        else
            last = body
        end
        if attempt < 3 then
            task.wait(0.5 * attempt)
        end
    end
    if cache[label] then
        local fn = loadstring(cache[label])
        if fn then
            return fn
        end
    end
    error("Dependency " .. tostring(label) .. " unavailable: " .. tostring(last))
end

local libraryLoader = remoteChunk("https://raw.githubusercontent.com/bevankeren/BeverlyLIB/main/Library.lua", "BeverlyLIB_Library")
local managerLoader
pcall(function()
    managerLoader = remoteChunk("https://raw.githubusercontent.com/bevankeren/BeverlyLIB/main/addons/SaveManager.lua", "BeverlyLIB_SaveManager")
end)

-- Safe Game Module References
local ClientData
pcall(function()
    ClientData = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("Client"):WaitForChild("ClientData"))
end)

local Remotes = ReplicatedStorage:WaitForChild("Remotes")

local function getServerData()
    return (ClientData and ClientData.ServerData) or {}
end

local function getChar()
    return LocalPlayer.Character
end

local function getHRP(char)
    char = char or getChar()
    return char and char:FindFirstChild("HumanoidRootPart")
end

local function getHum(char)
    char = char or getChar()
    return char and char:FindFirstChildOfClass("Humanoid")
end

local function getModelPosition(inst)
    if not inst or not inst.Parent then return nil end
    if inst:IsA("BasePart") then return inst.Position end
    local hrp = inst:FindFirstChild("HumanoidRootPart")
    if hrp and hrp:IsA("BasePart") then return hrp.Position end
    local head = inst:FindFirstChild("Head")
    if head and head:IsA("BasePart") then return head.Position end
    if inst:IsA("Model") then
        local ok, piv = pcall(function() return inst:GetPivot().Position end)
        if ok and typeof(piv) == "Vector3" then return piv end
    end
    local part = inst:FindFirstChildWhichIsA("BasePart", true)
    return part and part.Position or nil
end

local function getCharRemote(name)
    local char = getChar()
    local handler = char and char:FindFirstChild("CharacterHandler")
    local remFolder = handler and handler:FindFirstChild("Remotes")
    return remFolder and remFolder:FindFirstChild(name)
end

local function fireCharRemote(name, ...)
    local r = getCharRemote(name)
    if r and r:IsA("RemoteEvent") then
        r:FireServer(...)
        return true
    end
    return false
end

local function getMainClientModule(name)
    local char = getChar()
    local mc = char and char:FindFirstChild("MainClient")
    local mod = mc and mc:FindFirstChild(name)
    if mod and mod:IsA("ModuleScript") then
        local ok, res = pcall(require, mod)
        if ok and type(res) == "table" then
            return res
        end
    end
    return nil
end

-- State
local S = {
    version = "2.2.0",
    live = true,
    unloading = false,
    connections = {},
    tasks = {},
    espDrawings = {},
    espFallbackGuis = {},
    hookedQTE = {},
    hookedCE = nil,
    hookedDialogue = nil,
    hookedLockOn = nil,
    origNamecall = nil,
    uiPrefs = {
        theme = "Graphite Silver",
    },
    faction = {
        mode = "Auto (Detect)", -- "Auto (Detect)" | "Marine" | "Pirate"
        skipFriendlyMarineMobs = true,
        prioritizePirateMobs = true,
        marineMisconductGuard = true,
        marineTakedownJail = true,
        autoArrestDownedPirates = false,
        autoRepeatable = false,
        repeatableStatus = "Idle",
        repeatableClaimed = 0,
        prioritizeMarineMobs = false,
        resolved = "Pirate",
        actual = "Unknown",
        status = "Auto",
    },
    farm = {
        enabled = false,
        autoBoss = false,
        bossServerHop = false,
        mode = "Nearest Mob",
        specificMob = "",
        specificBoss = "Any Nearest Boss",
        positionMode = "Above",
        distance = 8,
        maxRange = 50,
        autoEquipWeapon = false,
        autoM1 = true,
        fastM1 = true,
        instaKill = false,
        instaKillThreshold = 80,
        instaKillMethod = "Health (0)",
        instaKillRange = 150,
        viewNetOwner = false,
        autoCritical = false,
        autoSkills = false,
        autoExecute = false,
        healInSky = false,
        healThreshold = 35,
        healingNow = false,
        skillInterval = 1.4,
        ignoreOthersPrivate = true,
        prioritizeOwnPrivate = true,
    },
    mission = {
        enabled = false,
        mode = "PvE",
        status = "Idle",
        activeName = "-",
        completed = 0,
        enemies = {},
        objects = {},
        zones = {},
        escort = nil,
    },
    outpost = {
        enabled = false,
        target = "Auto (Best Purse)",
        hangDepth = 9,
        status = "Idle",
        captured = 0,
        lastPurse = "",
    },
    islandBoss = {
        enabled = false,
        target = "All Island Bosses",
        underDepth = 8.5,
        useSkills = true,
        autoEquipWeapon = true,
        autoActivateSigil = true,
        lootChest = true,
        postKillWait = 5,
        serverHopIfAllDead = false,
        cycleDelay = 5,
        status = "Idle",
        killed = 0,
        chestsLooted = 0,
    },
    ship = {
        enabled = false,
        boatId = "Auto (Best Owned)",
        orderTier = "Highest Open",
        boardingChoice = "Renown",
        underDepth = 8.2,
        loopDelay = 10,
        useBoost = true,
        useSkills = true,
        autoEquipWeapon = true,
        lootSeaChest = true,
        status = "Idle",
        phase = "Idle",
        cycles = 0,
        chestsLooted = 0,
        activeOrder = (E.FourBluesHub and E.FourBluesHub.State and E.FourBluesHub.State.ship and E.FourBluesHub.State.ship.activeOrder) or nil,
        lastBoard = (E.FourBluesHub and E.FourBluesHub.State and E.FourBluesHub.State.ship and E.FourBluesHub.State.ship.lastBoard) or nil,
        lastBoardAt = 0,
    },
    fish = {
        enabled = false,
        autoEquipRod = true,
        autoFaceWater = true,
        autoBuyBait = true,
        baitType = "Any (Auto)",
        buyBaitType = "Worm Bait",
        buyBatch = 10,
        minTier = 1,
        catchDelay = 3.15,
        perfectCatch = true,
        status = "Idle",
        caught = 0,
        skipped = 0,
        lastTier = "-",
    },
    parry = {
        autoParry = false,
        parryEffects = true,
        parryTelegraph = true,
        parryMelee = true,
        animParry = true,
        parryProjectiles = true,
        hitboxCheck = true,
        predictVelocity = true,
        viewHitbox = false,
        logHud = false,
        logSkips = false,
        pingComp = true,
        smartEvade = true,
        postureSafeDodge = true,
        dodgeHeavyProj = true,
        persistCalibration = true,
        pauseM1ForParry = true,
        autoDodgeUnparryable = true,
        parryOrange = true,
        autoFace = true,
        range = 28,
        meleeRange = 16,
        reactionDelayMs = 35,
        m1WindupMs = 360,
        critWindupMs = 420,
        leadMs = 65,
        holdMs = 130,
        autoQTE = false,
        parryCount = 0,
        perfectParryCount = 0,
        perfectEvadeCount = 0,
        dodgeCount = 0,
        qteCount = 0,
        parryingUntil = 0,
        lastSource = "None",
    },
    lockOn = {
        enabled = false,
        cameraLock = true,
        faceTarget = true,
        skillAim = true,
        silentPitch = true,
        targetMode = "Players & Mobs", -- "Players & Mobs" | "Players Only" | "Mobs Only" | "Bosses Only"
        priority = "Cursor / Crosshair", -- "Cursor / Crosshair" | "Nearest Distance" | "Lowest HP"
        aimPart = "HumanoidRootPart", -- "HumanoidRootPart" | "Head" | "Torso"
        onTargetLost = "Switch Next", -- "Switch Next" | "Unlock" | "Wait Reacquire"
        maxRange = 250,
        useFov = true,
        fovRadius = 240,
        camSmooth = 42, -- 5..100 (100 = instant hard lock)
        camHeightOffset = 0.4,
        prediction = true,
        autoPingPred = true,
        predictionSec = 0.11,
        ignoreFriends = true,
        skipSameFaction = false,
        skipDowned = false,
        wallCheck = false,
        showHighlight = true,
        showBillboard = true,
        showTracer = true,
        showFovCircle = false,
        status = "Unlocked",
    },
    story = {
        enabled = false,
        arc = "Auto (Active / Next Story)",
        autoDialogue = false,
        autoMinigames = true,
        autoSkipCutscene = true,
        autoCombat = true,
        useUnderFarm = true,
        underDepth = 8.2,
        autoSkills = true,
        autoCritical = false,
        autoEquipWeapon = true,
        autoMission = true,
        antiStuckSkip = true,
        status = "Idle",
        currentQuest = "-",
        currentTask = "-",
        stuckSeconds = 0,
        completedCount = 0,
        skipCount = 0,
    },
    haki = {
        autoBuso = false,
        autoKen = false,
        autoConqueror = false,
        autoConqFarm = false,
        conqMinMobs = 4,
        conqChargeSec = 1.5,
        conqHoverHeight = 8.0,
        conqFarmStatus = "Idle",
        autoEmission = false,
        autoObsTrial = false,
        trialHud = false,
        obsLeadMs = 130,
        obsDodged = 0,
        obsParried = 0,
        autoStats = false,
        statTarget = "Strength",
        statInterval = 1.0,
        lastBusoAt = 0,
        lastKenAt = 0,
        lastConqAt = 0,
    },
    quest = {
        autoQuest = false,
        autoClaim = true,
        autoReach = true,
        autoInteract = false,
        reachTargets = {},
    },
    world = {
        autoHopLoot = false,
        includeChests = true,
        includeFruits = true,
        includeFinds = false,
        instaLootOpened = false,
        chestMinRarity = "All",
        autoHopServerEmpty = false,
        dealerAlert = false,
        dealerAutoBuy = false,
        dealerWantedFruit = "Any Mythic/Legendary",
        dealerStatus = "Scanning...",
        underDepth = 3.2,
        islandStreamWait = 1.8,
        boatBoost = false,
        chestsLooted = 0,
        fruitsCollected = 0,
        hopStatus = "Idle",
    },
    fruitNotifier = {
        enabled = true,
        soundAlert = true,
        hudBanner = true,
        autoCollect = false,
        webhookAlert = true,
        detectedCount = 0,
        status = "Watching...",
        lastFruit = nil,
        activeFruits = {},
    },
    movement = {
        hybridTP = true,
        tpThreshold = 60,
        useTween = true,
        tweenSpeed = 180,
        walkSpeedEnabled = false,
        walkSpeed = 32,
        jumpHeightEnabled = false,
        jumpHeight = 14,
        flyEnabled = false,
        flySpeed = 200,
        noclip = false,
        clickTP = false,
        infGeppo = false,
        noDashCooldown = false,
        noFallDamage = false,
        noSlow = false,
        oxygenGuard = false,
        antiBurn = false,
        instantPrompts = false,
        noScreenShake = false,
        autoEat = false,
        tpBackOnDeath = false,
        infZoom = false,
    },
    esp = {
        mobs = false,
        players = true,
        playersFar = true,
        advancedPlayers = true,
        playerChams = true,
        healthBar = true,
        fruits = false,
        chests = false,
        chestItems = true,
        npcs = false,
        boxes = true,
        tracers = false,
        fullBright = false,
        customFov = false,
        fovValue = 70,
        nameSpoof = false,
        playerRadar = true,
        radarLiveOnly = true,
        radarMaxRows = 5,
        radarMaxRange = 15000,
        maxDistance = 15000,
    },
    safety = {
        antiAFK = true,
        staffDetect = true,
        staffAction = "Notify + Stop",
        nearbyRetreat = false,
        alertedStaff = {},
        nearbyRange = 90,
        playerGuard = true,
        playerGuardDist = 300,
        playerNearActive = false,
        playerGuardPaused = false,
        playerNearName = nil,
        playerNearDist = nil,
        webhookUrl = "",
        webhookFruits = true,
        webhookChests = true,
        webhookStaff = true,
        webhookDealer = true,
    },
}

local API = { State = S }
E.FourBluesHub = API

local function addConn(conn)
    if conn then
        table.insert(S.connections, conn)
    end
    return conn
end

local function spawnLoop(name, fn)
    local co = task.spawn(function()
        while S.live and not S.unloading and E.FourBluesLoadEpoch == loadEpoch do
            local ok, err = pcall(fn)
            if not ok then
                warn("[BeverlyHub FourBlues][" .. name .. "] " .. tostring(err))
                task.wait(1)
            end
        end
    end)
    table.insert(S.tasks, co)
    return co
end

-- Themes
local DEFAULT_UI_THEME = "Graphite Silver"
local UI_THEME_ORDER = {
    "Graphite Silver",
    "Moss + Lime",
    "Legacy Mono",
    "Obsidian Rose",
    "Nordic Slate",
    "Catppuccin Mocha",
    "Midnight Espresso",
    "Deep Ocean",
    "Strawberry Milk",
}

local UI_THEMES = {
    ["Graphite Silver"] = { light = false, palette = {
        BackgroundColor = Color3.fromRGB(19, 19, 21),
        MainColor = Color3.fromRGB(31, 31, 34),
        SurfaceColor = Color3.fromRGB(23, 23, 25),
        AccentColor = Color3.fromRGB(186, 187, 192),
        DarkAccentColor = Color3.fromRGB(136, 137, 141),
        OutlineColor = Color3.fromRGB(54, 54, 58),
        InlineColor = Color3.fromRGB(42, 42, 45),
        HoverColor = Color3.fromRGB(43, 43, 47),
        FontColor = Color3.fromRGB(224, 224, 226),
        MutedFontColor = Color3.fromRGB(132, 132, 136),
        ToggleOffColor = Color3.fromRGB(31, 31, 34),
        RedColor = Color3.fromRGB(228, 86, 98),
        DestructiveColor = Color3.fromRGB(186, 54, 68),
    }},
    ["Moss + Lime"] = { light = false, palette = {
        BackgroundColor = Color3.fromRGB(13, 21, 17),
        MainColor = Color3.fromRGB(21, 34, 27),
        SurfaceColor = Color3.fromRGB(16, 25, 20),
        AccentColor = Color3.fromRGB(211, 246, 107),
        DarkAccentColor = Color3.fromRGB(151, 178, 80),
        OutlineColor = Color3.fromRGB(53, 74, 60),
        InlineColor = Color3.fromRGB(39, 55, 45),
        HoverColor = Color3.fromRGB(34, 48, 39),
        FontColor = Color3.fromRGB(238, 244, 233),
        MutedFontColor = Color3.fromRGB(137, 144, 136),
        ToggleOffColor = Color3.fromRGB(21, 34, 27),
        RedColor = Color3.fromRGB(232, 92, 96),
        DestructiveColor = Color3.fromRGB(186, 58, 66),
    }},
    ["Legacy Mono"] = { light = false, palette = {
        BackgroundColor = Color3.fromRGB(14, 14, 15),
        MainColor = Color3.fromRGB(20, 20, 22),
        SurfaceColor = Color3.fromRGB(16, 16, 17),
        AccentColor = Color3.fromRGB(232, 232, 236),
        DarkAccentColor = Color3.fromRGB(166, 166, 170),
        OutlineColor = Color3.fromRGB(36, 36, 39),
        InlineColor = Color3.fromRGB(28, 28, 31),
        HoverColor = Color3.fromRGB(33, 33, 36),
        FontColor = Color3.fromRGB(236, 236, 240),
        MutedFontColor = Color3.fromRGB(136, 136, 140),
        ToggleOffColor = Color3.fromRGB(20, 20, 22),
        RedColor = Color3.fromRGB(230, 82, 92),
        DestructiveColor = Color3.fromRGB(184, 52, 64),
    }},
    ["Obsidian Rose"] = { light = false, palette = {
        BackgroundColor = Color3.fromRGB(18, 15, 19),
        MainColor = Color3.fromRGB(34, 28, 36),
        SurfaceColor = Color3.fromRGB(25, 21, 27),
        AccentColor = Color3.fromRGB(225, 92, 132),
        DarkAccentColor = Color3.fromRGB(172, 60, 96),
        OutlineColor = Color3.fromRGB(58, 45, 58),
        InlineColor = Color3.fromRGB(40, 32, 42),
        HoverColor = Color3.fromRGB(45, 36, 48),
        FontColor = Color3.fromRGB(244, 234, 239),
        MutedFontColor = Color3.fromRGB(168, 146, 158),
        ToggleOffColor = Color3.fromRGB(68, 54, 68),
        RedColor = Color3.fromRGB(235, 80, 102),
        DestructiveColor = Color3.fromRGB(190, 48, 72),
    }},
    ["Nordic Slate"] = { light = false, palette = {
        BackgroundColor = Color3.fromRGB(22, 26, 33),
        MainColor = Color3.fromRGB(40, 47, 58),
        SurfaceColor = Color3.fromRGB(30, 36, 46),
        AccentColor = Color3.fromRGB(108, 182, 226),
        DarkAccentColor = Color3.fromRGB(68, 134, 178),
        OutlineColor = Color3.fromRGB(60, 70, 86),
        InlineColor = Color3.fromRGB(44, 52, 64),
        HoverColor = Color3.fromRGB(50, 58, 72),
        FontColor = Color3.fromRGB(234, 240, 248),
        MutedFontColor = Color3.fromRGB(148, 162, 182),
        ToggleOffColor = Color3.fromRGB(68, 78, 96),
        RedColor = Color3.fromRGB(230, 92, 102),
        DestructiveColor = Color3.fromRGB(186, 58, 70),
    }},
    ["Catppuccin Mocha"] = { light = false, palette = {
        BackgroundColor = Color3.fromRGB(24, 24, 37),
        MainColor = Color3.fromRGB(43, 44, 62),
        SurfaceColor = Color3.fromRGB(30, 30, 46),
        AccentColor = Color3.fromRGB(203, 166, 247),
        DarkAccentColor = Color3.fromRGB(154, 118, 206),
        OutlineColor = Color3.fromRGB(69, 71, 90),
        InlineColor = Color3.fromRGB(49, 50, 68),
        HoverColor = Color3.fromRGB(54, 56, 76),
        FontColor = Color3.fromRGB(205, 214, 244),
        MutedFontColor = Color3.fromRGB(147, 153, 178),
        ToggleOffColor = Color3.fromRGB(80, 84, 108),
        RedColor = Color3.fromRGB(243, 139, 168),
        DestructiveColor = Color3.fromRGB(200, 94, 126),
    }},
    ["Midnight Espresso"] = { light = false, palette = {
        BackgroundColor = Color3.fromRGB(21, 17, 15),
        MainColor = Color3.fromRGB(42, 34, 29),
        SurfaceColor = Color3.fromRGB(30, 24, 20),
        AccentColor = Color3.fromRGB(218, 152, 92),
        DarkAccentColor = Color3.fromRGB(168, 108, 56),
        OutlineColor = Color3.fromRGB(70, 56, 46),
        InlineColor = Color3.fromRGB(48, 38, 32),
        HoverColor = Color3.fromRGB(54, 44, 38),
        FontColor = Color3.fromRGB(242, 232, 222),
        MutedFontColor = Color3.fromRGB(166, 146, 132),
        ToggleOffColor = Color3.fromRGB(76, 62, 52),
        RedColor = Color3.fromRGB(224, 92, 82),
        DestructiveColor = Color3.fromRGB(182, 58, 50),
    }},
    ["Deep Ocean"] = { light = false, palette = {
        BackgroundColor = Color3.fromRGB(13, 21, 28),
        MainColor = Color3.fromRGB(24, 40, 52),
        SurfaceColor = Color3.fromRGB(18, 30, 40),
        AccentColor = Color3.fromRGB(56, 194, 198),
        DarkAccentColor = Color3.fromRGB(36, 142, 150),
        OutlineColor = Color3.fromRGB(42, 68, 86),
        InlineColor = Color3.fromRGB(28, 48, 62),
        HoverColor = Color3.fromRGB(34, 56, 72),
        FontColor = Color3.fromRGB(228, 242, 246),
        MutedFontColor = Color3.fromRGB(134, 162, 176),
        ToggleOffColor = Color3.fromRGB(48, 72, 88),
        RedColor = Color3.fromRGB(234, 92, 102),
        DestructiveColor = Color3.fromRGB(188, 56, 68),
    }},
    ["Strawberry Milk"] = { light = true, palette = {
        BackgroundColor = Color3.fromRGB(246, 224, 230),
        MainColor = Color3.fromRGB(244, 214, 222),
        SurfaceColor = Color3.fromRGB(253, 241, 244),
        AccentColor = Color3.fromRGB(186, 48, 88),
        DarkAccentColor = Color3.fromRGB(148, 32, 66),
        OutlineColor = Color3.fromRGB(220, 174, 187),
        InlineColor = Color3.fromRGB(236, 198, 209),
        HoverColor = Color3.fromRGB(238, 202, 212),
        FontColor = Color3.fromRGB(54, 20, 34),
        MutedFontColor = Color3.fromRGB(122, 74, 90),
        ToggleOffColor = Color3.fromRGB(214, 168, 182),
        RedColor = Color3.fromRGB(204, 40, 72),
        DestructiveColor = Color3.fromRGB(164, 26, 54),
    }},
}

-- ============================================================================
-- SMOOTH CFRAME GLIDE ENGINE (NO TWEENSERVICE RESTART JITTER)
-- ============================================================================
local moveState = {
    active = false,
    targetCF = nil,
    getter = nil,
    continuous = false,
    onArrived = nil,
}

local savedCollide = {}

local function restoreCollisions()
    if S.movement.noclip then return end
    for part, orig in pairs(savedCollide) do
        if part and part.Parent and part:IsA("BasePart") then
            part.CanCollide = orig
        end
        savedCollide[part] = nil
    end
end

local function setCharNoclip()
    local char = getChar()
    if not char then return end
    for _, p in ipairs(char:GetDescendants()) do
        if p:IsA("BasePart") and p.CanCollide then
            if savedCollide[p] == nil then
                savedCollide[p] = true
            end
            p.CanCollide = false
        end
    end
end

local farmGyro = nil

local function cleanupFarmGyro(standUpright)
    if farmGyro then
        pcall(function() farmGyro:Destroy() end)
        farmGyro = nil
    end
    local hum = getHum()
    if hum then
        hum.AutoRotate = true
        if hum.PlatformStand then
            hum.PlatformStand = false
        end
        pcall(hum.SetStateEnabled, hum, Enum.HumanoidStateType.Swimming, true)
    end
    if standUpright then
        local hrp = getHRP()
        if hrp then
            local lv = hrp.CFrame.LookVector
            local flat = Vector3.new(lv.X, 0, lv.Z)
            if flat.Magnitude < 0.01 then flat = Vector3.zAxis end
            hrp.CFrame = CFrame.lookAt(hrp.Position, hrp.Position + flat.Unit)
        end
    end
end

local function applyFarmGyro(hrp, cf)
    if not hrp or not cf then return end
    if not farmGyro or farmGyro.Parent ~= hrp then
        if farmGyro then pcall(function() farmGyro:Destroy() end) end
        farmGyro = Instance.new("BodyGyro")
        farmGyro.Name = "BeverlyFarmGyro"
        farmGyro.MaxTorque = Vector3.new(math.huge, math.huge, math.huge)
        farmGyro.P = 1e6
        farmGyro.D = 0
        farmGyro.CFrame = cf
        farmGyro.Parent = hrp
    else
        farmGyro.CFrame = cf
    end
end

local function cancelMove()
    local wasContinuous = moveState.continuous
    moveState.active = false
    moveState.targetCF = nil
    moveState.getter = nil
    moveState.continuous = false
    moveState.onArrived = nil
    cleanupFarmGyro(wasContinuous)
    restoreCollisions()
end

local function moveToCFrame(targetCF, forceInstant, onArrived)
    local hrp = getHRP()
    if not hrp then return end
    local dist = (hrp.Position - targetCF.Position).Magnitude
    local shouldTP = (forceInstant == true)
        or (forceInstant ~= false and S.movement.hybridTP and dist > (S.movement.tpThreshold or 60))
        or (forceInstant ~= false and not S.movement.useTween)

    if shouldTP then
        cancelMove()
        local fh = getMainClientModule("FallHandler")
        if fh and type(fh.SetFallImmunity) == "function" then
            pcall(fh.SetFallImmunity, fh, 5)
        end
        hrp.AssemblyLinearVelocity = Vector3.zero
        hrp.AssemblyAngularVelocity = Vector3.zero
        hrp.CFrame = targetCF
        if onArrived then pcall(onArrived) end
        return
    end
    moveState.active = true
    moveState.targetCF = targetCF
    moveState.getter = nil
    moveState.continuous = false
    moveState.onArrived = onArrived
end

local function followTargetGetter(getter)
    moveState.active = true
    moveState.getter = getter
    moveState.targetCF = nil
    moveState.continuous = true
    moveState.onArrived = nil
end

API.MoveToCFrame = moveToCFrame
API.CancelMove = cancelMove

-- Click TP (Ctrl + Left Click)
addConn(UserInputService.InputBegan:Connect(function(input, gameProcessed)
    if gameProcessed or not S.live or S.unloading then return end
    if S.movement.clickTP and input.UserInputType == Enum.UserInputType.MouseButton1 then
        if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) or UserInputService:IsKeyDown(Enum.KeyCode.RightControl) then
            local mouse = LocalPlayer:GetMouse()
            if mouse and mouse.Hit then
                moveToCFrame(CFrame.new(mouse.Hit.Position + Vector3.new(0, 3.5, 0)))
            end
        end
    end
end))

-- ============================================================================
-- WORLD / ENTITY / QUEST HELPERS
-- ============================================================================
local function parseVector3(val)
    if typeof(val) == "Vector3" then return val end
    if type(val) == "string" then
        local x, y, z = val:match("^%s*([%-%.%d]+)%s*,%s*([%-%.%d]+)%s*,%s*([%-%.%d]+)%s*$")
        if x and y and z then
            return Vector3.new(tonumber(x), tonumber(y), tonumber(z))
        end
    end
    return nil
end

local function isEntityDowned(model)
    if not model or not model.Parent then return false end
    local state = model:GetAttribute("ServerState")
    if state ~= "Unconscious" and state ~= "KnockedDown" then return false end
    return getModelPosition(model) ~= nil
end

local function isEntityAlive(model)
    if not model or not model.Parent then return false end
    local hum = model:FindFirstChildOfClass("Humanoid")
    if hum and hum.Health <= 0 then return false end
    local state = model:GetAttribute("ServerState")
    if state == "Dying" or state == "Unconscious" or state == "Fainted" then return false end
    return getModelPosition(model) ~= nil
end

local function isMobEntity(model)
    if not model or model == getChar() then return false end
    if Players:GetPlayerFromCharacter(model) then return false end
    if model:GetAttribute("QuestPrivateFollower") == true then
        return false
    end
    return model:GetAttribute("MobType") ~= nil or model:GetAttribute("EntityId") ~= nil
end

do
    local cachedPvPRules, cachedPvPZoneData = false, false
    local function getPvPModules()
        if cachedPvPRules == false then
            local okR, r = pcall(function() return require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("Shared"):WaitForChild("PvPRules")) end)
            cachedPvPRules = (okR and type(r) == "table") and r or nil
        end
        if cachedPvPZoneData == false then
            local okZ, z = pcall(function() return require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("Shared"):WaitForChild("PvPZoneData")) end)
            cachedPvPZoneData = (okZ and type(z) == "table") and z or nil
        end
        return cachedPvPRules, cachedPvPZoneData
    end

    function API.IsInSafeZone(pos)
        if typeof(pos) ~= "Vector3" then
            local hrp = getHRP()
            pos = hrp and hrp.Position or nil
        end
        if not pos then return false, nil end
        local rules, zdata = getPvPModules()
        if not (rules and zdata and type(zdata.Zones) == "table" and type(rules.InShape) == "function") then
            return false, nil
        end
        for _, zone in ipairs(zdata.Zones) do
            local ok, inside = pcall(rules.InShape, zone, pos)
            if ok and inside == true then
                return true, zone.Name
            end
        end
        return false, nil
    end

    function API.IsGoaLevelGateBlocked(targetPlayer)
        if not targetPlayer or targetPlayer == LocalPlayer then return false end
        local rules, zdata = getPvPModules()
        local gate = zdata and zdata.LevelGates and zdata.LevelGates["Goa Kingdom"]
        if not (rules and gate and type(rules.GapBlocked) == "function") then return false end
        local sd = getServerData()
        local myLvl = tonumber(sd.Level or LocalPlayer:GetAttribute("Level")) or 1
        local otherLvl = tonumber(targetPlayer:GetAttribute("Level"))
        if not otherLvl then return false end
        local ok, blocked = pcall(rules.GapBlocked, gate, myLvl, otherLvl)
        return ok and blocked == true
    end
end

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

-- ============================================================================
-- MASTERPIECE DYNAMIC ANIM-ID + EXACT HITBOX + PROJECTILE AUTO PARRY & DODGE v3
-- ============================================================================
do
    local function _initParryEngine()
        local HttpService = game:GetService("HttpService")
        local StatsService = game:GetService("Stats")
        local CoreGui = game:GetService("CoreGui")

        local PE = {
            animDb = {},
            animCount = 0,
            learned = {},
            learnedLocked = {},
            learnedCount = 0,
            pending = {},
            activeAnims = setmetatable({}, { __mode = "k" }),
            watchedEntities = setmetatable({}, { __mode = "k" }),
            watchedAnimators = setmetatable({}, { __mode = "k" }),
            lastDefendGlobal = 0,
            lastDefendByAttacker = setmetatable({}, { __mode = "k" }),
            lastDefendCtx = nil,
            parryWindowStartedAt = 0,
            parryWindowActive = false,
            blockToken = 0,
            lastEvadeStepAt = 0,
            nextPendingId = 0,
            lastAnimSeen = "-",
            lastHitboxInfo = "-",
            lastPingMs = 0,
            projDefs = {},
            projDefCount = 0,
            activeProjectiles = {},
            projSimMod = nil,
            vizCount = 0,
            calDirty = false,
            lastCalSaveAt = 0,
            -- Structured Parry Log & Telemetry
            logs = {},
            logSeq = 0,
            logDirty = true,
            stats = {
                parry = 0,
                evade = 0,
                block = 0,
                hit = 0,
                defBlock = 0,
                defDodge = 0,
                skip = 0,
                deltaSumMs = 0,
                deltaCount = 0,
            },
            hudGui = nil,
            hudBody = nil,
            hudHeader = nil,
            conqChargeRadius = setmetatable({}, { __mode = "k" }),
            conqChargeRanges = setmetatable({}, { __mode = "k" }),
            bristleStanceUntil = setmetatable({}, { __mode = "k" }),
            bombBodyGlowUntil = setmetatable({}, { __mode = "k" }),
        }
        S._parryEngine = PE

        local CAL_PATH = "BeverlyHub/FourBlues/parry_cal_v5.json"
        local MAX_LOGS = 200

        local function extractAnimId(raw)
            if not raw then return nil end
            return string.match(tostring(raw), "%d+")
        end

        local function getPingSec()
            local pingMs = nil
            pcall(function()
                local net = StatsService and StatsService:FindFirstChild("Network")
                local items = net and net:FindFirstChild("ServerStatsItem")
                local dp = items and items:FindFirstChild("Data Ping")
                if dp then
                    local v = tonumber(dp:GetValue())
                    if v and v > 0 then pingMs = v end
                end
            end)
            if pingMs then
                pingMs = math.clamp(pingMs, 0, 350)
                PE.lastPingMs = math.floor(pingMs + 0.5)
            end
            return (PE.lastPingMs or 0) / 1000
        end

        local function serverToClock(serverTs)
            if type(serverTs) ~= "number" or serverTs <= 0 then return nil end
            return os.clock() + (serverTs - Workspace:GetServerTimeNow())
        end

        local function shortName(model)
            if not model then return "Global" end
            local n = tostring(model.Name or "?")
            return (n:gsub("_%d+%.%d+$", ""))
        end

        -- ====================================================================
        -- PARRY LOG & TELEMETRY RECORDER
        -- ====================================================================
        local function pushLog(evType, attacker, source, info)
            if evType == "SKIP" and not S.parry.logSkips then return end
            PE.logSeq = PE.logSeq + 1
            local st = PE.stats
            if evType == "PARRY" then st.parry = st.parry + 1
            elseif evType == "EVADE" then st.evade = st.evade + 1
            elseif evType == "BLOCK" then st.block = st.block + 1
            elseif evType == "HIT" then st.hit = st.hit + 1
            elseif evType == "DEF_BLK" then st.defBlock = st.defBlock + 1
            elseif evType == "DEF_DDG" then st.defDodge = st.defDodge + 1
            elseif evType == "SKIP" then st.skip = st.skip + 1 end

            local dMs = info and info.deltaMs or nil
            if type(dMs) == "number" and (evType == "PARRY" or evType == "BLOCK" or evType == "HIT") then
                st.deltaSumMs = st.deltaSumMs + dMs
                st.deltaCount = st.deltaCount + 1
            end

            local rec = {
                seq = PE.logSeq,
                ts = os.date("%H:%M:%S"),
                clk = math.floor(os.clock() * 1000) / 1000,
                ev = evType,
                att = shortName(attacker),
                src = tostring(source or "-"),
                animId = info and info.animId or "-",
                tPos = info and info.tPos or nil,
                tLen = info and info.tLen or nil,
                tSpd = info and info.tSpd or nil,
                frac = info and info.frac or nil,
                deltaMs = dMs,
                dist = info and info.dist or nil,
                fwd = info and info.fwd or nil,
                side = info and info.side or nil,
                hb = info and info.hb or "-",
                ping = PE.lastPingMs,
                mySt = info and info.mySt or "-",
                note = info and info.note or nil,
            }
            table.insert(PE.logs, rec)
            if #PE.logs > MAX_LOGS then
                table.remove(PE.logs, 1)
            end
            PE.logDirty = true
        end
        PE.pushLog = pushLog

        function PE.formatLogLine(rec)
            local dStr = rec.deltaMs and string.format(" d:%+dms", math.floor(rec.deltaMs + 0.5)) or ""
            local posStr = (rec.tPos and rec.tLen) and string.format(" @%.2f/%.2f", rec.tPos, rec.tLen) or ""
            local geoStr = rec.dist and string.format(" r:%.1f(f:%.1f,s:%.1f)", rec.dist, rec.fwd or 0, rec.side or 0) or ""
            local noteStr = rec.note and (" [" .. tostring(rec.note) .. "]") or ""
            return string.format("[%s] %-7s | %s | %s%s%s%s | %dms%s",
                rec.ts, rec.ev, rec.att, rec.src, dStr, posStr, geoStr, rec.ping or 0, noteStr)
        end

        function PE.getLogSummaryText()
            local st = PE.stats
            local totalImpacts = st.parry + st.block + st.hit
            local perfRate = (totalImpacts > 0) and math.floor((st.parry / totalImpacts) * 100 + 0.5) or 0
            local avgDelta = (st.deltaCount > 0) and math.floor((st.deltaSumMs / st.deltaCount) + 0.5) or 0
            return string.format("Perf:%d (%d%%) | Blk:%d | Hit:%d | Ev:%d | AvgΔ:%+dms | Logs:%d",
                st.parry, perfRate, st.block, st.hit, st.evade, avgDelta, #PE.logs)
        end

        function PE.getRecentLogsText(maxRows)
            local n = #PE.logs
            if n == 0 then return "No combat events logged yet." end
            local count = math.min(n, maxRows or 10)
            local lines = {}
            for i = n, n - count + 1, -1 do
                table.insert(lines, PE.formatLogLine(PE.logs[i]))
            end
            return table.concat(lines, "\n")
        end

        function PE.clearLogs()
            table.clear(PE.logs)
            PE.logSeq = 0
            PE.stats.parry = 0
            PE.stats.evade = 0
            PE.stats.block = 0
            PE.stats.hit = 0
            PE.stats.defBlock = 0
            PE.stats.defDodge = 0
            PE.stats.skip = 0
            PE.stats.deltaSumMs = 0
            PE.stats.deltaCount = 0
            PE.logDirty = true
        end

        function PE.exportLogsJSON()
            local payload = {
                exportedAt = os.date("%Y-%m-%d %H:%M:%S"),
                pingMs = PE.lastPingMs,
                settings = {
                    leadMs = S.parry.leadMs,
                    holdMs = S.parry.holdMs,
                    range = S.parry.range,
                    hitboxCheck = S.parry.hitboxCheck,
                    predictVelocity = S.parry.predictVelocity,
                    pingComp = S.parry.pingComp,
                },
                stats = PE.stats,
                learnedCount = PE.learnedCount,
                learned = PE.learned,
                logs = PE.logs,
            }
            local ok, encoded = pcall(HttpService.JSONEncode, HttpService, payload)
            return ok and encoded or "{}"
        end

        function PE.saveLogsToFile()
            if type(writefile) ~= "function" then return false, "writefile unavailable" end
            local json = PE.exportLogsJSON()
            local fname = "BeverlyHub/FourBlues/parry_log_latest.json"
            local ok, err = pcall(function()
                if type(makefolder) == "function" and type(isfolder) == "function" then
                    if not isfolder("BeverlyHub") then makefolder("BeverlyHub") end
                    if not isfolder("BeverlyHub/FourBlues") then makefolder("BeverlyHub/FourBlues") end
                end
                writefile(fname, json)
            end)
            return ok, ok and fname or tostring(err)
        end

        -- Persistent calibration load/save (validated against PE.animDb so Idle/Walk can NEVER load!)
        local function loadSavedCalibrations()
            if not S.parry.persistCalibration then return end
            if type(isfile) ~= "function" or type(readfile) ~= "function" then return end
            pcall(function()
                if not isfile(CAL_PATH) then return end
                local raw = readfile(CAL_PATH)
                if type(raw) ~= "string" or #raw < 2 then return end
                local dec = HttpService:JSONDecode(raw)
                if type(dec) ~= "table" then return end
                local loaded = 0
                for idStr, val in pairs(dec) do
                    local num = tonumber(val)
                    if type(idStr) == "string" and PE.animDb[idStr] and num and num >= 0.14 and num <= 0.88 then
                        PE.learned[idStr] = num
                        loaded = loaded + 1
                    end
                end
                PE.learnedCount = loaded
            end)
        end

        local function flushSavedCalibrations(force)
            if not S.parry.persistCalibration or not PE.calDirty then return end
            local now = os.clock()
            if not force and (now - PE.lastCalSaveAt) < 5.0 then return end
            if type(writefile) ~= "function" then return end
            PE.calDirty = false
            PE.lastCalSaveAt = now
            pcall(function()
                if type(makefolder) == "function" and type(isfolder) == "function" then
                    if not isfolder("BeverlyHub") then makefolder("BeverlyHub") end
                    if not isfolder("BeverlyHub/FourBlues") then makefolder("BeverlyHub/FourBlues") end
                end
                writefile(CAL_PATH, HttpService:JSONEncode(PE.learned))
            end)
        end
        PE.flushCalibrations = flushSavedCalibrations

        function PE.resetCalibrations()
            table.clear(PE.learned)
            table.clear(PE.learnedLocked)
            PE.learnedCount = 0
            PE.calDirty = false
            pcall(function()
                if type(delfile) == "function" and type(isfile) == "function" and isfile(CAL_PATH) then
                    delfile(CAL_PATH)
                end
            end)
        end

        local function setLearnedFrac(idStr, newFrac, lockIt)
            local entry = idStr and PE.animDb[idStr] or nil
            if not entry or type(newFrac) ~= "number" then return end
            newFrac = math.clamp(newFrac, 0.14, 0.88)
            if entry.precision and type(entry.hitFrac) == "number" then
                newFrac = math.clamp(newFrac, math.max(0.14, entry.hitFrac - 0.14), math.min(0.88, entry.hitFrac + 0.14))
            end
            if PE.learned[idStr] == nil then
                PE.learnedCount = PE.learnedCount + 1
            end
            PE.learned[idStr] = newFrac
            if lockIt ~= nil then
                PE.learnedLocked[idStr] = lockIt
            end
            PE.calDirty = true
        end

        -- ====================================================================
        -- 1. UNIVERSAL ANIMATION CATALOG (Styles + Skills + Bosses + DF + Mobs)
        -- ====================================================================
        local function buildAnimCatalog()
            local NON_ATTACK_SUB = {
                "idle", "walk", "sleep", "wake", "roost", "preen", "intro", "defeat",
                "stun", "victim", "grabhold", "grabmiss", "constricthold", "constrictrelease",
                "deathrollhold", "deathrollmiss", "fidget", "getup", "standup", "liedown",
                "graze", "equip", "sheathe", "unsheathe", "block", "dodge", "deflected",
                "grip", "carry", "climb", "swim", "flourish", "stance", "powerup", "windup",
                "winded", "retreat", "grounded", "curl", "uncoil", "settle", "notice",
                "afraid", "earflick", "taunt", "roar", "hiss", "screech", "rattle", "strafe",
                "hanging", "chill", "crouch", "roaming", "glide", "hover", "flap", "revive",
                "jail", "bail", "clean", "cook", "crate", "dialogue", "dock", "bucket",
                "captive", "bombdefuse", "breakfree", "drink up", "_look", "_search",
                "_rest", "_sit", "_fall", "_death", "_land", "_lay", "deathfall",
                "clash", "reload", "flip", "knockdown", "hitreaction", "thrashmiss",
                "aircrash", "wingguard", "latchshake", "sit2",
            }
            local NON_ATTACK_EXACT = {
                ["run"] = true, ["jump"] = true, ["fall"] = true, ["falling"] = true,
                ["sit"] = true, ["rest"] = true, ["look"] = true, ["search"] = true,
                ["death"] = true, ["land"] = true, ["lay"] = true, ["eat"] = true,
                ["drink"] = true, ["dash"] = true, ["dashw"] = true, ["dasha"] = true,
                ["dashs"] = true, ["dashd"] = true, ["airdash"] = true, ["parry"] = true,
                ["parrying1"] = true, ["parrying2"] = true, ["sprint"] = true,
                ["feint"] = true, ["hold"] = true, ["miss"] = true, ["release"] = true,
                ["crash"] = true, ["down"] = true, ["takeoff"] = true,
            }
            local NON_ATTACK_IDS = {
                -- Logia / Tremor non-attacks & counter stances (5)
                ["110593097641668"] = true, ["138576551607188"] = true, ["134093744964033"] = true,
                ["112806612410819"] = true, ["95449816491455"]  = true,
                -- Paramecia / Races / Misc non-attacks & counter stances (25)
                ["88065103360946"]  = true, ["126029792752341"] = true, ["112826186949047"] = true,
                ["96275182879147"]  = true, ["117704823276617"] = true, ["138034830460192"] = true,
                ["132018232333178"] = true, ["92084984648077"]  = true, ["91304692520877"]  = true,
                ["86539479653388"]  = true, ["73598183493874"]  = true, ["102629936147748"] = true,
                ["140378500923125"] = true, ["91302120680481"]  = true, ["88984722570827"]  = true,
                ["104060863650558"] = true, ["138647332952959"] = true, ["134807581308685"] = true,
                ["114218393883655"] = true, ["128584807197964"] = true, ["76069024334030"]  = true,
                ["91051975581281"]  = true, ["100439232297710"] = true, ["111634052318670"] = true,
                ["131519824061419"] = true,
                -- Swords/Guns/Martial/Bosses/Creatures non-attacks (6)
                ["105846234965825"] = true, ["98210348088130"]  = true, ["100524401614590"] = true,
                ["75432966804683"]  = true, ["92965362217415"]  = true, ["107468855940459"] = true,
                -- StyleAnimations Clash & Rifle.Reload false positives (15)
                ["138278918807178"] = true, ["108764506063981"] = true, ["119389147217157"] = true,
                ["112783971735403"] = true, ["115935609555664"] = true, ["115975678740242"] = true,
                ["117799759836794"] = true, ["120473407862992"] = true, ["127772350852109"] = true,
                ["135174582239385"] = true, ["135232693398809"] = true, ["139713570893557"] = true,
                ["74690316942787"]  = true, ["81081601073376"]  = true, ["119486934699817"] = true,
                -- Sonnar & GoaCentipede spawn/intro/wake non-attacks (3)
                ["132462828797874"] = true, ["85175034883848"]  = true, ["115231198731404"] = true,
            }
            local function isNonAttackKey(key)
                local low = string.lower(tostring(key or ""))
                if low:find("deathrollcatch", 1, true) or low:find("murakumo sheathe", 1, true) then return false end
                if NON_ATTACK_EXACT[low] then return true end
                for _, tok in ipairs(NON_ATTACK_SUB) do
                    if low:find(tok, 1, true) then return true end
                end
                return false
            end

            local function isHeavyStyle(styleName)
                local low = string.lower(tostring(styleName or ""))
                return low:find("club", 1, true) or low:find("spear", 1, true)
                    or low:find("bisento", 1, true) or low:find("nodachi", 1, true)
                    or low:find("great", 1, true)
                    or low:find("axe", 1, true) or low:find("hammer", 1, true)
                    or low:find("polearm", 1, true)
            end

            local function isGunStyle(styleName)
                local low = string.lower(tostring(styleName or ""))
                return low:find("gun", 1, true) or low:find("flintlock", 1, true) or low:find("rifle", 1, true)
            end

            local function registerAnim(idRaw, info, forcePrecision)
                local idStr = extractAnimId(idRaw)
                if not idStr or idStr == "0" or #idStr < 5 then return end
                if not forcePrecision and NON_ATTACK_IDS[idStr] then return end
                local isNew = (PE.animDb[idStr] == nil)
                PE.animDb[idStr] = info
                if isNew then
                    PE.animCount = PE.animCount + 1
                end
            end

            local mods = ReplicatedStorage:FindFirstChild("Modules")
            local shared = mods and mods:FindFirstChild("Shared")
            local ah = shared and shared:FindFirstChild("AnimationHandler")
            local animsFolder = ah and ah:FindFirstChild("Animations")

            -- Empirically calibrated M1 defaults:
            -- Live 1SS/Katana forensic capture proved M1 clips (len ~0.58-0.65s @ spd 0.85) hit at ~0.55-0.63 of clip (~370-440ms), NOT 0.34!
            local function walkStyleTable(tbl, styleName, depth)
                if type(tbl) ~= "table" or depth > 5 then return end
                local hasA5 = (tbl.Attack5 ~= nil)
                for k, v in pairs(tbl) do
                    local keyStr = tostring(k)
                    if type(v) == "string" or type(v) == "number" then
                        if not isNonAttackKey(keyStr) then
                            local lowK = string.lower(keyStr)
                            local heavy = isHeavyStyle(styleName)
                            local gun = isGunStyle(styleName)
                            local isCrit = lowK:find("crit", 1, true) or lowK:find("sprint", 1, true)
                                or lowK:find("lunge", 1, true) or lowK:find("heavy", 1, true) or lowK:find("aerial", 1, true)
                            if gun and not isCrit then
                                -- Gun M1s (Flintlock/Rifle/DualGun Attack1..5): fast bullet at close/mid range needs AnimID with strict narrow aim cone (prevents bystander whiff spam!)
                                registerAnim(v, {
                                    name = tostring(styleName) .. ":" .. keyStr,
                                    kind = "M1",
                                    hitFrac = 0.46,
                                    fallbackSec = 0.30,
                                    range = 26.0,
                                    width = 4.2,
                                    lunge = 1.0,
                                    projVel = 200,
                                    isGunM1 = true,
                                    aoe = false,
                                    action = "Block",
                                    isSkill = false,
                                    isDashMove = false,
                                })
                            else
                                local hitFrac = heavy and 0.58 or 0.56
                                local fallbackSec = heavy and 0.42 or 0.38
                                local rng = heavy and 11.0 or 9.2
                                local wid = heavy and 7.6 or 6.6
                                local lunge = heavy and 2.0 or 1.5
                                if isCrit then
                                    hitFrac = gun and 0.42 or (heavy and 0.55 or 0.52)
                                    fallbackSec = gun and 0.34 or (heavy and 0.48 or 0.44)
                                    rng = gun and 28.0 or (heavy and 14.5 or 12.5)
                                    wid = gun and 4.8 or (heavy and 8.4 or 7.6)
                                    lunge = 4.5
                                elseif lowK:find("attack5", 1, true) or lowK:find("finisher", 1, true) or (not hasA5 and lowK:find("attack4", 1, true)) then
                                    hitFrac = heavy and 0.62 or 0.60
                                    fallbackSec = heavy and 0.45 or 0.41
                                    rng = heavy and 11.8 or 9.8
                                    wid = heavy and 7.8 or 7.0
                                    lunge = 2.2
                                end
                                registerAnim(v, {
                                    name = tostring(styleName) .. ":" .. keyStr,
                                    kind = isCrit and "Crit" or "M1",
                                    hitFrac = hitFrac,
                                    fallbackSec = fallbackSec,
                                    range = rng,
                                    width = wid,
                                    lunge = lunge,
                                    projVel = gun and 200 or nil,
                                    isGunM1 = gun or nil,
                                    aoe = false,
                                    action = "Block",
                                    isSkill = false,
                                    isDashMove = isCrit,
                                })
                            end
                        end
                    elseif type(v) == "table" then
                        walkStyleTable(v, (depth == 0) and keyStr or styleName, depth + 1)
                    end
                end
            end

            local function classifySkillAnim(styleName, fullMove)
                local low = string.lower(tostring(styleName) .. " " .. tostring(fullMove))
                local isGrab = low:find("grab", 1, true) or low:find("_pin", 1, true) or low:find(" pin", 1, true)
                    or low:find("constrict", 1, true) or low:find("latch", 1, true) or low:find("encierro", 1, true)
                    or low:find("snatch", 1, true) or low:find("parasite", 1, true) or low:find("pyre grasp", 1, true)
                    or low:find("deathrollcatch", 1, true) or low:find("tailcatch", 1, true) or low:find("tooth gum", 1, true)
                    or low:find("maul", 1, true) or low:find("choke", 1, true) or low:find("thrashcatch", 1, true)
                    or low:find("helmet splitter", 1, true)
                    or (low:find("throw", 1, true) and not low:find("dice", 1, true))

                local isProjCast = low:find("ranged slash", 1, true) or low:find("rankyaku", 1, true)
                    or low:find("bird dance", 1, true) or low:find("36 pound", 1, true) or low:find("shimi daikon", 1, true)
                    or low:find("water spit", 1, true) or low:find("water bullet", 1, true) or low:find("bubble bat", 1, true)
                    or low:find("fire fist", 1, true) or low:find("flame emperor", 1, true) or low:find("flame higan", 1, true)
                    or low:find("ice ball", 1, true) or low:find("pheasant beak", 1, true) or low:find("sacred jewel", 1, true)
                    or low:find("sacred mirror", 1, true) or low:find("amaterasu", 1, true) or low:find("divine rain", 1, true)
                    or low:find("feather volley", 1, true) or low:find("feathervolley", 1, true) or low:find("kindling shot", 1, true)
                    or low:find("last light", 1, true) or low:find("boomerang", 1, true) or low:find("venomspit", 1, true)
                    or low:find("poisonspit", 1, true) or low:find("flamegust", 1, true) or low:find("wind gust", 1, true)
                    or low:find("nose fancy", 1, true) or low:find("sables", 1, true) or low:find("sea quake", 1, true)
                    or low:find("mixed bumaki", 1, true)

                local isMulti = low:find("spin", 1, true) or low:find("gatling", 1, true) or low:find("barrage", 1, true)
                    or low:find("flurry", 1, true) or low:find("frenzy", 1, true) or low:find("three hit", 1, true)
                    or low:find("triple", 1, true) or low:find("whirl", 1, true)
                    or low:find("thousand light", 1, true) or low:find("atonement", 1, true) or low:find("yasakani", 1, true)
                    or low:find("party table", 1, true) or low:find("spectre", 1, true)
                    or low:find("diable jambe", 1, true) or low:find("36 pound", 1, true)

                local isDash = low:find("dash", 1, true) or low:find("lunge", 1, true)
                    or (low:find("charge", 1, true) and not low:find("discharge", 1, true))
                    or low:find("pounce", 1, true) or low:find("dive", 1, true) or low:find("swoop", 1, true)
                    or low:find("rush", 1, true) or low:find("blitz", 1, true) or low:find("drill", 1, true)
                    or low:find("lion song", 1, true) or low:find("light-speed", 1, true) or low:find("bounding", 1, true)
                    or low:find("raid", 1, true) or low:find("onigiri", 1, true) or low:find("iai flash", 1, true)
                    or low:find("jetstream", 1, true) or low:find("leap", 1, true) or low:find("collier", 1, true)
                    or low:find("bird dance", 1, true) or low:find("bellyslide", 1, true)
                    or low:find("talon attack", 1, true) or low:find("airrake", 1, true)

                local isAoE = low:find("slam", 1, true) or low:find("stomp", 1, true) or low:find("quake", 1, true)
                    or low:find("ground", 1, true) or low:find("spin", 1, true) or low:find("whirl", 1, true)
                    or low:find("ripple", 1, true) or low:find("eruption", 1, true) or low:find("ice age", 1, true)
                    or low:find("pillar", 1, true) or (low:find("ring", 1, true) and not low:find("string", 1, true))
                    or low:find("burst", 1, true) or low:find("explosion", 1, true) or low:find("explode", 1, true)
                    or low:find("bomb", 1, true) or low:find("shake the world", 1, true)
                    or low:find("gekishin", 1, true) or low:find("conqueror", 1, true) or low:find("bell choir", 1, true)
                    or low:find("toll", 1, true) or low:find("downburst", 1, true) or low:find("cloudfall", 1, true)
                    or low:find("girasole", 1, true) or low:find("vulture drop", 1, true) or low:find("bellyflop", 1, true)
                    or low:find("buffet", 1, true) or low:find("enjomo", 1, true) or low:find("fire ring", 1, true)
                    or low:find("hibashira", 1, true) or low:find("entei", 1, true) or low:find("shima", 1, true)
                    or low:find("bedrock", 1, true) or low:find("prison", 1, true)
                    or low:find("skyfall", 1, true) or low:find("blazingtakeoff", 1, true)
                    or low:find("sandambush", 1, true) or low:find("tailsweep", 1, true)

                local hitFrac = isMulti and 0.25 or (isDash and 0.36 or (isAoE and 0.46 or 0.42))
                local fallbackSec = isMulti and 0.30 or (isDash and 0.36 or (isAoE and 0.48 or 0.40))
                local rng = isProjCast and 12.5 or (isDash and 24 or (isAoE and 19 or 14))
                local wid = isDash and 8.5 or 8.0
                local lunge = isDash and 10.0 or (isAoE and 2.0 or 3.5)
                local multiHits = isMulti and 3 or 1
                local multiInt = isMulti and 0.24 or 0
                if low:find("gatling", 1, true) or low:find("barrage", 1, true) or low:find("thousand light", 1, true) then
                    multiHits = 5
                    multiInt = 0.16
                elseif low:find("spin", 1, true) or low:find("frenzy", 1, true) then
                    multiHits = 4
                    multiInt = 0.23
                end

                return {
                    name = (styleName == fullMove or fullMove == "") and tostring(styleName) or (tostring(styleName) .. ":" .. tostring(fullMove)),
                    kind = "Skill",
                    hitFrac = hitFrac,
                    fallbackSec = fallbackSec,
                    range = rng,
                    width = wid,
                    lunge = lunge,
                    aoe = isAoE and not isProjCast,
                    action = isGrab and "Dodge" or "Block",
                    isSkill = true,
                    isProjCast = isProjCast,
                    isDashMove = isDash,
                    multiHits = multiHits,
                    multiInterval = multiInt,
                }
            end

            local function walkSkillTable(tbl, styleName, movePath, depth)
                if type(tbl) ~= "table" or depth > 5 then return end
                for k, v in pairs(tbl) do
                    local keyStr = tostring(k)
                    if type(v) == "string" or type(v) == "number" then
                        if not isNonAttackKey(keyStr) then
                            local fullMove = movePath ~= "" and (movePath .. "." .. keyStr) or keyStr
                            registerAnim(v, classifySkillAnim(styleName, fullMove))
                        end
                    elseif type(v) == "table" then
                        local nextStyle = (depth == 0) and keyStr or styleName
                        local nextMove = (depth == 0) and "" or (movePath ~= "" and (movePath .. "." .. keyStr) or keyStr)
                        walkSkillTable(v, nextStyle, nextMove, depth + 1)
                    end
                end
            end

            if animsFolder then
                local styleMod = animsFolder:FindFirstChild("StyleAnimations")
                if styleMod and styleMod:IsA("ModuleScript") then
                    local okS, sTbl = pcall(require, styleMod)
                    if okS and type(sTbl) == "table" then walkStyleTable(sTbl, "Style", 0) end
                end
                local skillMod = animsFolder:FindFirstChild("SkillAnimations")
                if skillMod and skillMod:IsA("ModuleScript") then
                    local okSk, skTbl = pcall(require, skillMod)
                    if okSk and type(skTbl) == "table" then walkSkillTable(skTbl, "Skill", "", 0) end
                end
                -- NOTE: MobAnimations intentionally NOT walked — all 202 entries are non-combat locomotion/idle/stun/knockdown/clash anims!
                local miscMod = animsFolder:FindFirstChild("MiscAnimations")
                if miscMod and miscMod:IsA("ModuleScript") then
                    local okMs, msTbl = pcall(require, miscMod)
                    if okMs and type(msTbl) == "table" then
                        for _, kName in ipairs({
                            "ArlongWaterStrike", "ArlongReturnLeap",
                            "GuardLiftThrow", "GuardLiftThrowMirror",
                            "Relight",
                        }) do
                            if msTbl[kName] then
                                registerAnim(msTbl[kName], classifySkillAnim("Misc", kName))
                            end
                        end
                    end
                end
                local coreMod = animsFolder:FindFirstChild("CoreAnimations")
                if coreMod and coreMod:IsA("ModuleScript") then
                    local okCr, crTbl = pcall(require, coreMod)
                    if okCr and type(crTbl) == "table" then
                        for _, kName in ipairs({ "GeppoCounter", "GeppoCounterKick" }) do
                            if crTbl[kName] then
                                registerAnim(crTbl[kName], {
                                    name = "Core:" .. kName,
                                    kind = "Skill",
                                    hitFrac = (kName == "GeppoCounter") and 0.72 or 0.36,
                                    fallbackSec = (kName == "GeppoCounter") and 0.52 or 0.22,
                                    range = (kName == "GeppoCounter") and 60 or 15,
                                    width = 10.0,
                                    lunge = (kName == "GeppoCounter") and 30.0 or 5.0,
                                    aoe = true,
                                    action = "Block",
                                    isSkill = true,
                                    isDashMove = true,
                                })
                            end
                        end
                    end
                end
            end

            -- Complete Deduplicated Precision Overrides across all 8 Domains (436 AnimIDs, 0 dupes)
            -- Split into 4 nested sub-functions to stay far below Luau's 200-local & constructor limits!
-- Part 1: All 20 Combat Styles (M1 / Crit / Sprint / Lunge) (123 AnimIDs)
            local function registerOverridesPart1()
                local tbl = {
                    ["127854907223516"] = { name = "Katana:Attack1", kind = "M1", hitFrac = 0.565, fallbackSec = 0.39, range = 9.2, width = 6.6, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["135412657447927"] = { name = "Katana:Attack2", kind = "M1", hitFrac = 0.620, fallbackSec = 0.41, range = 9.2, width = 6.6, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["93503495277569"] = { name = "Katana:Attack3", kind = "M1", hitFrac = 0.545, fallbackSec = 0.37, range = 9.2, width = 6.6, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["77826698064342"] = { name = "Katana:Attack4", kind = "M1", hitFrac = 0.635, fallbackSec = 0.44, range = 9.8, width = 7.0, lunge = 2.2, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17421480880"] = { name = "Katana:CriticalAttack", kind = "Crit", hitFrac = 0.52, fallbackSec = 0.46, range = 14.5, width = 9.5, lunge = 5.5, isDashMove = true, aoe = true, action = "Block", isSkill = false, precision = true },
                    ["70427766241095"] = { name = "Sword:SprintAttack(Katana/Cutlass/Nodachi)", kind = "Crit", hitFrac = 0.44, fallbackSec = 0.38, range = 14.5, width = 8.4, lunge = 6.5, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["111276932224937"] = { name = "Cutlass:Attack1", kind = "M1", hitFrac = 0.56, fallbackSec = 0.38, range = 9.2, width = 6.6, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["100538454460051"] = { name = "Cutlass:Attack2", kind = "M1", hitFrac = 0.58, fallbackSec = 0.39, range = 9.2, width = 6.6, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["132442123839650"] = { name = "Cutlass:Attack3/4", kind = "M1", hitFrac = 0.58, fallbackSec = 0.40, range = 9.6, width = 6.8, lunge = 1.9, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17343462230"] = { name = "Cutlass:CriticalAttack", kind = "Crit", hitFrac = 0.56, fallbackSec = 0.55, range = 13.0, width = 8.0, lunge = 4.5, isDashMove = true, multiHits = 2, multiInterval = 0.22, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["107446958908450"] = { name = "Two Sword:Attack1", kind = "M1", hitFrac = 0.56, fallbackSec = 0.38, range = 9.4, width = 7.0, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["107373567733614"] = { name = "Two Sword:Attack2", kind = "M1", hitFrac = 0.58, fallbackSec = 0.39, range = 9.4, width = 7.0, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["80433297651869"] = { name = "Two Sword:Attack3", kind = "M1", hitFrac = 0.56, fallbackSec = 0.38, range = 9.4, width = 7.0, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["72685857050796"] = { name = "Two Sword:Attack4", kind = "M1", hitFrac = 0.61, fallbackSec = 0.42, range = 10.0, width = 7.4, lunge = 2.2, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["111141697197998"] = { name = "Two Sword:CriticalAttack", kind = "Crit", hitFrac = 0.50, fallbackSec = 0.44, range = 13.0, width = 8.2, lunge = 5.0, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["121027859338747"] = { name = "Two Sword:SprintAttack", kind = "Crit", hitFrac = 0.40, fallbackSec = 0.36, range = 14.5, width = 10.0, lunge = 7.0, isDashMove = true, multiHits = 2, multiInterval = 0.133, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["72706716440496"] = { name = "Three Sword:Attack1", kind = "M1", hitFrac = 0.56, fallbackSec = 0.38, range = 10.0, width = 7.4, lunge = 1.8, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["99704814914650"] = { name = "Three Sword:Attack2", kind = "M1", hitFrac = 0.57, fallbackSec = 0.39, range = 10.0, width = 7.4, lunge = 1.8, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["90012949968741"] = { name = "Three Sword:Attack3", kind = "M1", hitFrac = 0.56, fallbackSec = 0.38, range = 10.2, width = 7.6, lunge = 1.8, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["75572336472295"] = { name = "Three Sword:Attack4", kind = "M1", hitFrac = 0.61, fallbackSec = 0.43, range = 10.8, width = 7.8, lunge = 2.4, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["82101921523289"] = { name = "Three Sword:CriticalAttack", kind = "Crit", hitFrac = 0.52, fallbackSec = 0.46, range = 14.0, width = 8.8, lunge = 5.5, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["123516692336026"] = { name = "Three Sword:SprintAttack", kind = "Crit", hitFrac = 0.44, fallbackSec = 0.39, range = 14.5, width = 8.6, lunge = 6.5, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["115481481576087"] = { name = "Nodachi:Attack1", kind = "M1", hitFrac = 0.58, fallbackSec = 0.42, range = 11.4, width = 7.8, lunge = 2.0, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["85596644855260"] = { name = "Nodachi:Attack2", kind = "M1", hitFrac = 0.59, fallbackSec = 0.43, range = 11.4, width = 7.8, lunge = 2.0, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["97642928033946"] = { name = "Nodachi:Attack3", kind = "M1", hitFrac = 0.58, fallbackSec = 0.42, range = 11.4, width = 7.8, lunge = 2.0, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["88959629065473"] = { name = "Nodachi:Attack4", kind = "M1", hitFrac = 0.62, fallbackSec = 0.46, range = 12.2, width = 8.2, lunge = 2.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17489535041"] = { name = "Nodachi:CriticalAttack", kind = "Crit", hitFrac = 0.56, fallbackSec = 0.50, range = 15.0, width = 9.0, lunge = 5.0, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["140329810859097"] = { name = "Bisento:Attack1", kind = "M1", hitFrac = 0.58, fallbackSec = 0.42, range = 11.5, width = 7.8, lunge = 2.0, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["87024872996374"] = { name = "Bisento:Attack2", kind = "M1", hitFrac = 0.59, fallbackSec = 0.43, range = 11.5, width = 7.8, lunge = 2.0, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["129580198231315"] = { name = "Bisento:Attack3", kind = "M1", hitFrac = 0.58, fallbackSec = 0.42, range = 11.5, width = 7.8, lunge = 2.0, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["92415013257933"] = { name = "Bisento:Attack4", kind = "M1", hitFrac = 0.62, fallbackSec = 0.46, range = 12.2, width = 8.2, lunge = 2.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["129411465565813"] = { name = "Bisento:CriticalAttack", kind = "Crit", hitFrac = 0.56, fallbackSec = 0.50, range = 15.0, width = 9.5, lunge = 4.5, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["105260385862326"] = { name = "Bisento:SprintAttack", kind = "Crit", hitFrac = 0.46, fallbackSec = 0.42, range = 15.5, width = 7.4, lunge = 6.5, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17568859953"] = { name = "Spear:Attack1", kind = "M1", hitFrac = 0.57, fallbackSec = 0.41, range = 11.5, width = 7.0, lunge = 2.0, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17568861645"] = { name = "Spear:Attack2", kind = "M1", hitFrac = 0.58, fallbackSec = 0.41, range = 11.5, width = 7.0, lunge = 2.0, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17568862831"] = { name = "Spear:Attack3", kind = "M1", hitFrac = 0.57, fallbackSec = 0.41, range = 11.5, width = 7.0, lunge = 2.0, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17568864188"] = { name = "Spear:Attack4", kind = "M1", hitFrac = 0.58, fallbackSec = 0.41, range = 11.5, width = 7.0, lunge = 2.0, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17568865649"] = { name = "Spear:Attack5", kind = "M1", hitFrac = 0.62, fallbackSec = 0.46, range = 12.4, width = 7.4, lunge = 2.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17569248193"] = { name = "Spear:CriticalAttack", kind = "Crit", hitFrac = 0.48, fallbackSec = 0.40, range = 15.0, width = 7.6, lunge = 5.0, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17573785216"] = { name = "Spear:LungeAttack", kind = "Crit", hitFrac = 0.46, fallbackSec = 0.42, range = 15.5, width = 7.4, lunge = 6.5, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17543596996"] = { name = "Club:Attack1", kind = "M1", hitFrac = 0.58, fallbackSec = 0.43, range = 10.8, width = 7.8, lunge = 2.0, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17543598248"] = { name = "Club:Attack2", kind = "M1", hitFrac = 0.59, fallbackSec = 0.43, range = 10.8, width = 7.8, lunge = 2.0, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17543599846"] = { name = "Club:Attack3", kind = "M1", hitFrac = 0.58, fallbackSec = 0.43, range = 10.8, width = 7.8, lunge = 2.0, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17543601179"] = { name = "Club:Attack4", kind = "M1", hitFrac = 0.59, fallbackSec = 0.43, range = 10.8, width = 7.8, lunge = 2.0, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17543602449"] = { name = "Club:Attack5", kind = "M1", hitFrac = 0.62, fallbackSec = 0.46, range = 12.5, width = 10.0, lunge = 2.5, aoe = true, action = "Block", isSkill = false, precision = true },
                    ["17552208648"] = { name = "Club:CriticalAttack", kind = "Crit", hitFrac = 0.58, fallbackSec = 0.52, range = 14.0, width = 9.5, lunge = 4.5, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17552214803"] = { name = "Club:LungeAttack", kind = "Crit", hitFrac = 0.52, fallbackSec = 0.46, range = 14.5, width = 8.4, lunge = 6.5, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["72375700665672"] = { name = "Black Leg:Attack1", kind = "M1", hitFrac = 0.54, fallbackSec = 0.36, range = 9.0, width = 6.6, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["92623099842909"] = { name = "Black Leg:Attack2", kind = "M1", hitFrac = 0.55, fallbackSec = 0.37, range = 9.0, width = 6.6, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["96970696236282"] = { name = "Black Leg:Attack3", kind = "M1", hitFrac = 0.54, fallbackSec = 0.36, range = 9.2, width = 6.8, lunge = 1.8, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["116093833165557"] = { name = "Black Leg:Attack4", kind = "M1", hitFrac = 0.59, fallbackSec = 0.40, range = 9.8, width = 7.0, lunge = 2.2, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["97899876637184"] = { name = "Black Leg:Attack4Air", kind = "M1", hitFrac = 0.44, fallbackSec = 0.35, range = 12.0, width = 7.8, lunge = 3.5, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17464974947"] = { name = "Black Leg:CriticalAttack", kind = "Crit", hitFrac = 0.36, fallbackSec = 0.34, range = 14.0, width = 8.2, lunge = 6.0, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["103862437765188"] = { name = "Black Leg:SprintAttack", kind = "Crit", hitFrac = 0.38, fallbackSec = 0.34, range = 15.0, width = 8.2, lunge = 7.5, isDashMove = true, multiHits = 3, multiInterval = 0.19, multiIntervals = { 0.16, 0.367 }, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["117759319045682"] = { name = "Black Leg:SprintAttackAir", kind = "Crit", hitFrac = 0.38, fallbackSec = 0.34, range = 15.0, width = 8.5, lunge = 7.5, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17432124783"] = { name = "Boxing/Auxerre:Attack1", kind = "M1", hitFrac = 0.54, fallbackSec = 0.36, range = 8.8, width = 6.4, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17432125941"] = { name = "Boxing/Auxerre:Attack2", kind = "M1", hitFrac = 0.55, fallbackSec = 0.36, range = 8.8, width = 6.4, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17432126992"] = { name = "Boxing/Auxerre:Attack3", kind = "M1", hitFrac = 0.54, fallbackSec = 0.36, range = 8.8, width = 6.4, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17432127860"] = { name = "Boxing/Auxerre:Attack4", kind = "M1", hitFrac = 0.58, fallbackSec = 0.39, range = 9.4, width = 6.8, lunge = 2.2, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["126312935696879"] = { name = "Boxing/Auxerre:CriticalAttack", kind = "Crit", hitFrac = 0.50, fallbackSec = 0.44, range = 13.5, width = 7.6, lunge = 5.5, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17440310378"] = { name = "Boxing/Auxerre:LungeAttack", kind = "Crit", hitFrac = 0.46, fallbackSec = 0.40, range = 13.5, width = 7.4, lunge = 7.0, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["101962287677434"] = { name = "Boxing/Auxerre:SprintAttack", kind = "Crit", hitFrac = 0.44, fallbackSec = 0.38, range = 13.0, width = 7.4, lunge = 6.0, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17539442323"] = { name = "Brawler:Attack1", kind = "M1", hitFrac = 0.56, fallbackSec = 0.39, range = 9.2, width = 6.8, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17539484127"] = { name = "Brawler:Attack2", kind = "M1", hitFrac = 0.57, fallbackSec = 0.39, range = 9.2, width = 6.8, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17539486947"] = { name = "Brawler:Attack3", kind = "M1", hitFrac = 0.56, fallbackSec = 0.39, range = 9.2, width = 6.8, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17539488124"] = { name = "Brawler:Attack4", kind = "M1", hitFrac = 0.57, fallbackSec = 0.39, range = 9.2, width = 6.8, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17539489298"] = { name = "Brawler:Attack5", kind = "M1", hitFrac = 0.61, fallbackSec = 0.44, range = 10.2, width = 7.4, lunge = 2.4, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17653120994"] = { name = "Brawler:CriticalAttack", kind = "Crit", hitFrac = 0.60, fallbackSec = 0.58, range = 14.0, width = 12.0, lunge = 2.5, isDashMove = false, aoe = true, action = "Block", isSkill = false, precision = true },
                    ["17539497837"] = { name = "Brawler:SprintAttack", kind = "Crit", hitFrac = 0.46, fallbackSec = 0.40, range = 13.0, width = 7.6, lunge = 6.0, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["117635798375817"] = { name = "Fist:Attack1", kind = "M1", hitFrac = 0.55, fallbackSec = 0.37, range = 8.8, width = 6.4, lunge = 1.5, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["93715070604862"] = { name = "Fist:Attack2", kind = "M1", hitFrac = 0.56, fallbackSec = 0.37, range = 8.8, width = 6.4, lunge = 1.5, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["114975584790284"] = { name = "Fist:Attack3", kind = "M1", hitFrac = 0.55, fallbackSec = 0.37, range = 8.8, width = 6.4, lunge = 1.5, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["103283233578171"] = { name = "Fist:Attack4", kind = "M1", hitFrac = 0.59, fallbackSec = 0.40, range = 9.4, width = 6.8, lunge = 2.0, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17313240313"] = { name = "Fist/FishmanKarate:CriticalAttack", kind = "Crit", hitFrac = 0.50, fallbackSec = 0.44, range = 12.5, width = 7.6, lunge = 5.0, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["96300062607986"] = { name = "Fist:SprintAttack", kind = "Crit", hitFrac = 0.45, fallbackSec = 0.38, range = 12.5, width = 7.2, lunge = 5.5, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17553603262"] = { name = "Fishman Karate:Attack1", kind = "M1", hitFrac = 0.55, fallbackSec = 0.37, range = 9.0, width = 6.8, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17553604219"] = { name = "Fishman Karate:Attack2", kind = "M1", hitFrac = 0.56, fallbackSec = 0.37, range = 9.0, width = 6.8, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17553604871"] = { name = "Fishman Karate:Attack3", kind = "M1", hitFrac = 0.55, fallbackSec = 0.37, range = 9.0, width = 6.8, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17553605461"] = { name = "Fishman Karate:Attack4", kind = "M1", hitFrac = 0.56, fallbackSec = 0.37, range = 9.0, width = 6.8, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17553606145"] = { name = "Fishman Karate:Attack5", kind = "M1", hitFrac = 0.60, fallbackSec = 0.42, range = 9.8, width = 7.4, lunge = 2.2, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17553602090"] = { name = "Fishman Karate:LungeAttack", kind = "Crit", hitFrac = 0.45, fallbackSec = 0.39, range = 13.0, width = 7.6, lunge = 6.0, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["122345620320555"] = { name = "Muay Thai:Attack1", kind = "M1", hitFrac = 0.54, fallbackSec = 0.36, range = 9.0, width = 6.6, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["73742035815017"] = { name = "Muay Thai:Attack2", kind = "M1", hitFrac = 0.55, fallbackSec = 0.36, range = 9.0, width = 6.6, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["80311685004319"] = { name = "Muay Thai:Attack3", kind = "M1", hitFrac = 0.54, fallbackSec = 0.36, range = 9.0, width = 6.6, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["75075069368877"] = { name = "Muay Thai:Attack4", kind = "M1", hitFrac = 0.59, fallbackSec = 0.40, range = 9.6, width = 7.0, lunge = 2.2, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["129044102583796"] = { name = "Muay Thai:CriticalAttack", kind = "Crit", hitFrac = 0.50, fallbackSec = 0.44, range = 13.0, width = 7.8, lunge = 5.0, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["80265367173116"] = { name = "Muay Thai:SprintAttack", kind = "Crit", hitFrac = 0.44, fallbackSec = 0.38, range = 13.5, width = 7.6, lunge = 6.5, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["138329394715996"] = { name = "Rokushiki:Attack1", kind = "M1", hitFrac = 0.54, fallbackSec = 0.36, range = 9.0, width = 6.6, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["93139562215363"] = { name = "Rokushiki:Attack2", kind = "M1", hitFrac = 0.55, fallbackSec = 0.36, range = 9.0, width = 6.6, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["105137240840395"] = { name = "Rokushiki:Attack3", kind = "M1", hitFrac = 0.54, fallbackSec = 0.36, range = 9.0, width = 6.6, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["73064071366201"] = { name = "Rokushiki:Attack4", kind = "M1", hitFrac = 0.59, fallbackSec = 0.40, range = 9.6, width = 7.0, lunge = 2.2, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["127727816216860"] = { name = "Rokushiki:CriticalAttack", kind = "Crit", hitFrac = 0.54, fallbackSec = 0.52, range = 14.0, width = 8.4, lunge = 5.5, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["117166615950054"] = { name = "Rokushiki:SprintAttack", kind = "Crit", hitFrac = 0.44, fallbackSec = 0.38, range = 13.5, width = 7.6, lunge = 6.5, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["71221262920821"] = { name = "Rokushiki:SprintAttack2", kind = "Crit", hitFrac = 0.28, fallbackSec = 0.24, range = 12.5, width = 7.5, lunge = 5.0, isDashMove = true, multiHits = 3, multiInterval = 0.14, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["124824847683073"] = { name = "Ryusoken:Attack1", kind = "M1", hitFrac = 0.55, fallbackSec = 0.37, range = 9.0, width = 6.6, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["128522137798390"] = { name = "Ryusoken:Attack2", kind = "M1", hitFrac = 0.56, fallbackSec = 0.37, range = 9.0, width = 6.6, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["73095232954177"] = { name = "Ryusoken:Attack3", kind = "M1", hitFrac = 0.55, fallbackSec = 0.37, range = 9.0, width = 6.6, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["79392450349226"] = { name = "Ryusoken:Attack4", kind = "M1", hitFrac = 0.60, fallbackSec = 0.41, range = 9.6, width = 7.0, lunge = 2.2, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["93001170425269"] = { name = "Ryusoken:CriticalAttack", kind = "Crit", hitFrac = 0.50, fallbackSec = 0.44, range = 13.0, width = 8.0, lunge = 5.0, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["122239325507902"] = { name = "Ryusoken:SprintAttack (Dash Grab)", kind = "Crit", hitFrac = 0.42, fallbackSec = 0.36, range = 16.0, width = 8.0, lunge = 8.0, isDashMove = true, aoe = false, action = "Dodge", isSkill = false, precision = true },
                    ["81829526416203"] = { name = "Ryusoken:SprintAttack2", kind = "Crit", hitFrac = 0.46, fallbackSec = 0.40, range = 8.5, width = 6.5, lunge = 2.5, isDashMove = false, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["100822018824793"] = { name = "Flintlock:Attack1", kind = "M1", hitFrac = 0.46, fallbackSec = 0.30, range = 26, width = 4.2, lunge = 1.0, projVel = 200, isGunM1 = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["88259024258659"] = { name = "Flintlock:Attack2", kind = "M1", hitFrac = 0.46, fallbackSec = 0.30, range = 26, width = 4.2, lunge = 1.0, projVel = 200, isGunM1 = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["90775024181031"] = { name = "Flintlock:Attack3", kind = "M1", hitFrac = 0.44, fallbackSec = 0.28, range = 26, width = 4.2, lunge = 1.0, projVel = 200, isGunM1 = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["123591092066378"] = { name = "Flintlock:Attack4", kind = "M1", hitFrac = 0.48, fallbackSec = 0.31, range = 26, width = 4.2, lunge = 1.0, projVel = 200, isGunM1 = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["87256071847945"] = { name = "Flintlock:CriticalAttack", kind = "Crit", hitFrac = 0.42, fallbackSec = 0.34, range = 30, width = 4.8, lunge = 2.0, projVel = 200, isGunM1 = true, isDashMove = false, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["82813303740372"] = { name = "Flintlock:SprintAttack", kind = "Crit", hitFrac = 0.42, fallbackSec = 0.34, range = 28, width = 4.6, lunge = 4.0, projVel = 200, isGunM1 = true, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["83016943520596"] = { name = "Flintlock:SprintAttackA", kind = "Crit", hitFrac = 0.42, fallbackSec = 0.34, range = 28, width = 4.6, lunge = 3.5, projVel = 200, isGunM1 = true, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["128256176741020"] = { name = "Flintlock:SprintAttackD", kind = "Crit", hitFrac = 0.42, fallbackSec = 0.34, range = 28, width = 4.6, lunge = 3.5, projVel = 200, isGunM1 = true, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["118916004493705"] = { name = "Rifle:Attack1", kind = "M1", hitFrac = 0.48, fallbackSec = 0.33, range = 30, width = 4.2, lunge = 1.0, projVel = 200, isGunM1 = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["92050643913920"] = { name = "Rifle:Attack2", kind = "M1", hitFrac = 0.48, fallbackSec = 0.33, range = 30, width = 4.2, lunge = 1.0, projVel = 200, isGunM1 = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["128370721219269"] = { name = "Rifle:Attack3", kind = "M1", hitFrac = 0.46, fallbackSec = 0.31, range = 30, width = 4.2, lunge = 1.0, projVel = 200, isGunM1 = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["93004268539502"] = { name = "Rifle:Attack4", kind = "M1", hitFrac = 0.50, fallbackSec = 0.34, range = 30, width = 4.2, lunge = 1.0, projVel = 200, isGunM1 = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17604777112"] = { name = "Rifle:CriticalAttack", kind = "Crit", hitFrac = 0.46, fallbackSec = 0.45, range = 65, width = 4.8, lunge = 0.0, projVel = 200, isGunM1 = true, isDashMove = false, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["108537231415603"] = { name = "Rifle:SprintAttack", kind = "Crit", hitFrac = 0.38, fallbackSec = 0.34, range = 34, width = 4.6, lunge = 4.0, projVel = 200, isGunM1 = true, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17595127814"] = { name = "DualGun:Attack1", kind = "M1", hitFrac = 0.45, fallbackSec = 0.29, range = 24, width = 4.2, lunge = 1.0, projVel = 200, isGunM1 = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17598825972"] = { name = "DualGun:Attack2", kind = "M1", hitFrac = 0.45, fallbackSec = 0.29, range = 24, width = 4.2, lunge = 1.0, projVel = 200, isGunM1 = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17595643016"] = { name = "DualGun:Attack3", kind = "M1", hitFrac = 0.44, fallbackSec = 0.28, range = 24, width = 4.2, lunge = 1.0, projVel = 200, isGunM1 = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17595645337"] = { name = "DualGun:Attack4", kind = "M1", hitFrac = 0.46, fallbackSec = 0.30, range = 24, width = 4.2, lunge = 1.0, projVel = 200, isGunM1 = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17595646143"] = { name = "DualGun:Attack5", kind = "M1", hitFrac = 0.48, fallbackSec = 0.32, range = 24, width = 4.2, lunge = 1.0, projVel = 200, isGunM1 = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17595649872"] = { name = "DualGun:CriticalAttack", kind = "Crit", hitFrac = 0.42, fallbackSec = 0.34, range = 26, width = 4.8, lunge = 3.0, projVel = 200, isGunM1 = true, isDashMove = false, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17595650767"] = { name = "DualGun:CriticalAttack2", kind = "Crit", hitFrac = 0.42, fallbackSec = 0.34, range = 26, width = 4.8, lunge = 3.0, projVel = 200, isGunM1 = true, isDashMove = false, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17601065541"] = { name = "DualGun:LungeAttack", kind = "Crit", hitFrac = 0.42, fallbackSec = 0.34, range = 28, width = 4.8, lunge = 5.0, projVel = 200, isGunM1 = true, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                }
                for idStr, info in pairs(tbl) do registerAnim(idStr, info, true) end
            end

            -- Part 2: Swords, Guns, Martial Arts, Haki & Core (102 AnimIDs)
            local function registerOverridesPart2()
                local tbl = {
                    ["123024904142806"] = { name = "1SS:36 Pound Phoenix", kind = "Skill", hitFrac = 0.52, fallbackSec = 0.46, range = 40.0, width = 11.5, lunge = 3.0, projVel = 150, multiHits = 3, multiInterval = 0.15, aoe = false, action = "Block", isSkill = true, isProjCast = true, precision = true },
                    ["112696268381822"] = { name = "1SS:Bird Dance", kind = "Skill", hitFrac = 0.49, fallbackSec = 0.42, range = 54.0, width = 16.5, lunge = 14.0, projVel = 160, isDashMove = true, aoe = false, action = "Block", isSkill = true, isProjCast = true, precision = true },
                    ["126137788013186"] = { name = "1SS:Flying Dragon Blaze", kind = "Skill", hitFrac = 0.48, fallbackSec = 0.46, range = 18.0, width = 10.5, lunge = 6.0, projVel = 150, isChargeSkill = true, deferToProjWhenCharged = true, aoe = false, action = "Block", isSkill = true, isProjCast = true, precision = true },
                    ["79608482598047"] = { name = "1SS:Lion Song", kind = "Skill", hitFrac = 0.24, fallbackSec = 0.46, range = 46.0, width = 13.0, lunge = 22.0, isDashMove = true, isChargeSkill = true, multiHits = 2, multiInterval = 0.38, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["115007418008557"] = { name = "1SS:Lion Song Finisher", kind = "Skill", hitFrac = 0.28, fallbackSec = 0.46, range = 46.0, width = 13.0, lunge = 22.0, isDashMove = true, isChargeSkill = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["132149039350688"] = { name = "2SS:Mixed Bumaki", kind = "Skill", hitFrac = 0.48, fallbackSec = 0.55, range = 16.0, width = 12.0, lunge = 3.0, projVel = 25, aoe = true, action = "Dodge", isSkill = true, isProjCast = true, precision = true },
                    ["94393743749422"] = { name = "2SS:Paradise Totsuka", kind = "Skill", hitFrac = 0.56, fallbackSec = 0.48, range = 28.0, width = 9.5, lunge = 14.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["77697259534644"] = { name = "2SS:Paradise Waterfall", kind = "Skill", hitFrac = 0.45, fallbackSec = 0.42, range = 26.0, width = 9.5, lunge = 14.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["122712660556974"] = { name = "2SS:Paradise Waterfall ParryDash", kind = "Skill", hitFrac = 0.34, fallbackSec = 0.28, range = 26.0, width = 9.5, lunge = 14.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["101642749377462"] = { name = "2SS:Shimi Daikon", kind = "Skill", hitFrac = 0.40, fallbackSec = 0.34, range = 17.5, width = 10.5, lunge = 5.5, projVel = 100, aoe = false, action = "Block", isSkill = true, isProjCast = true, precision = true },
                    ["106628875534410"] = { name = "3SS:Atonement 1", kind = "Skill", hitFrac = 0.26, fallbackSec = 0.28, range = 15.0, width = 10.0, lunge = 6.0, isDashMove = true, multiHits = 3, multiInterval = 0.18, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["107119971857410"] = { name = "3SS:Atonement 2", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.36, range = 16.0, width = 10.5, lunge = 6.0, isDashMove = false, multiHits = 1, multiInterval = 0, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["127170936799349"] = { name = "3SS:Atonement Full", kind = "Skill", hitFrac = 0.22, fallbackSec = 0.26, range = 16.0, width = 10.5, lunge = 6.5, isDashMove = true, multiHits = 4, multiInterval = 0.20, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["130171326921408"] = { name = "3SS:Hell Splitter", kind = "Skill", hitFrac = 0.32, fallbackSec = 0.36, range = 34.0, width = 10.0, lunge = 20.0, isDashMove = true, isChargeSkill = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["80850379792202"] = { name = "3SS:One Thousand Worlds 1", kind = "Skill", hitFrac = 0.55, fallbackSec = 0.55, range = 36.0, width = 11.0, lunge = 22.0, isDashMove = true, isChargeSkill = true, multiHits = 1, multiInterval = 0, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["104515021928159"] = { name = "3SS:One Thousand Worlds 2", kind = "Skill", hitFrac = 0.24, fallbackSec = 0.22, range = 36.0, width = 11.0, lunge = 22.0, isDashMove = true, isChargeSkill = true, multiHits = 1, multiInterval = 0, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["120102473741129"] = { name = "3SS:One Thousand Worlds Midair", kind = "Skill", hitFrac = 0.30, fallbackSec = 0.30, range = 34.0, width = 11.0, lunge = 20.0, isDashMove = true, isChargeSkill = true, multiHits = 1, multiInterval = 0, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["114177138218153"] = { name = "3SS:Purgatory Six Paths", kind = "Skill", hitFrac = 0.52, fallbackSec = 0.58, range = 30.0, width = 12.0, lunge = 14.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["88942012466227"] = { name = "Spearwing:Nimbus", kind = "Skill", hitFrac = 0.34, fallbackSec = 0.30, range = 15.0, width = 11.0, lunge = 5.0, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["131707483646967"] = { name = "Spearwing:DashNimbus", kind = "Skill", hitFrac = 0.36, fallbackSec = 0.32, range = 22.0, width = 10.5, lunge = 12.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["88898175327004"] = { name = "Spearwing:Jetstream", kind = "Skill", hitFrac = 0.36, fallbackSec = 0.34, range = 28.0, width = 9.0, lunge = 16.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["119546248065692"] = { name = "Spearwing:JetstreamAir", kind = "Skill", hitFrac = 0.34, fallbackSec = 0.32, range = 36.0, width = 9.5, lunge = 18.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["91975083640059"] = { name = "Spearwing:Whirlwind1", kind = "Skill", hitFrac = 0.32, fallbackSec = 0.28, range = 15.5, width = 11.0, lunge = 5.0, multiHits = 1, multiInterval = 0, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["100841796078299"] = { name = "Spearwing:Whirlwind2", kind = "Skill", hitFrac = 0.26, fallbackSec = 0.26, range = 16.0, width = 11.5, lunge = 6.0, multiHits = 2, multiInterval = 0.16, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["111123460110530"] = { name = "Spearwing:Whirlwind3", kind = "Skill", hitFrac = 0.22, fallbackSec = 0.24, range = 16.5, width = 12.0, lunge = 7.0, multiHits = 3, multiInterval = 0.15, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["103638251311226"] = { name = "Spearwing:Whirlwind4", kind = "Skill", hitFrac = 0.20, fallbackSec = 0.24, range = 17.0, width = 12.5, lunge = 8.0, multiHits = 4, multiInterval = 0.14, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["112636302413314"] = { name = "Spearwing:WhirlwindAir1", kind = "Skill", hitFrac = 0.34, fallbackSec = 0.28, range = 17.5, width = 14.0, lunge = 8.0, isDashMove = true, multiHits = 1, multiInterval = 0, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["134862620945090"] = { name = "Spearwing:WhirlwindAir2", kind = "Skill", hitFrac = 0.26, fallbackSec = 0.26, range = 18.0, width = 14.5, lunge = 9.0, isDashMove = true, multiHits = 2, multiInterval = 0.12, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["83443038671839"] = { name = "Spearwing:WhirlwindAir3", kind = "Skill", hitFrac = 0.22, fallbackSec = 0.25, range = 18.5, width = 14.5, lunge = 10.0, isDashMove = true, multiHits = 3, multiInterval = 0.12, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["111281382539755"] = { name = "Spearwing:WhirlwindAir4", kind = "Skill", hitFrac = 0.20, fallbackSec = 0.24, range = 19.0, width = 15.0, lunge = 11.0, isDashMove = true, multiHits = 4, multiInterval = 0.12, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["87923018603559"] = { name = "Rush:Drifting Descent Cutlass", kind = "Skill", hitFrac = 0.56, fallbackSec = 0.55, range = 16.5, width = 13.5, lunge = 10.0, isDashMove = true, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["131962833161292"] = { name = "Rush:Drifting Descent Katana", kind = "Skill", hitFrac = 0.56, fallbackSec = 0.55, range = 16.5, width = 13.5, lunge = 10.0, isDashMove = true, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["90375793765300"] = { name = "Rush:Drifting Descent Nodachi", kind = "Skill", hitFrac = 0.58, fallbackSec = 0.58, range = 19.0, width = 15.5, lunge = 11.0, isDashMove = true, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["124913364362337"] = { name = "Rush:Still Wind", kind = "Skill", hitFrac = 0.40, fallbackSec = 0.40, range = 24.0, width = 9.5, lunge = 14.0, isDashMove = true, multiHits = 2, multiInterval = 0.13, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["86216590835818"] = { name = "Rush:Twofold Split", kind = "Skill", hitFrac = 0.36, fallbackSec = 0.34, range = 24.0, width = 10.0, lunge = 14.0, isDashMove = true, multiHits = 2, multiInterval = 0.11, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["94744116692271"] = { name = "Rush:Twofold Split Bladework", kind = "Skill", hitFrac = 0.24, fallbackSec = 0.24, range = 26.0, width = 11.0, lunge = 16.0, isDashMove = true, multiHits = 3, multiInterval = 0.12, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["82232333115190"] = { name = "Rush:Twofold Split Plummet", kind = "Skill", hitFrac = 0.38, fallbackSec = 0.36, range = 22.0, width = 11.5, lunge = 12.0, isDashMove = true, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["108614821541067"] = { name = "Rush:Boreas", kind = "Skill", hitFrac = 0.38, fallbackSec = 0.34, range = 16.5, width = 9.0, lunge = 7.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["96057574372396"] = { name = "Rush:BoreasA", kind = "Skill", hitFrac = 0.38, fallbackSec = 0.34, range = 15.0, width = 9.0, lunge = 6.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["130844625226762"] = { name = "Rush:BoreasD", kind = "Skill", hitFrac = 0.38, fallbackSec = 0.34, range = 15.0, width = 9.0, lunge = 6.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["81988298001917"] = { name = "Double Up:DoubleUp1Flintlock", kind = "Skill", hitFrac = 0.72, fallbackSec = 0.56, range = 48.0, width = 6.0, lunge = 2.0, projVel = 200, multiHits = 2, multiInterval = 0.40, aoe = false, action = "Block", isSkill = true, isProjCast = true, precision = true },
                    ["81746076114562"] = { name = "Double Up:DoubleUp1Rifle", kind = "Skill", hitFrac = 0.70, fallbackSec = 0.58, range = 64.0, width = 6.0, lunge = 2.0, projVel = 200, multiHits = 2, multiInterval = 0.40, aoe = false, action = "Block", isSkill = true, isProjCast = true, precision = true },
                    ["117356197450139"] = { name = "Double Up:DoubleUp2Flintlock", kind = "Skill", hitFrac = 0.72, fallbackSec = 0.59, range = 45.0, width = 10.0, lunge = 16.0, isDashMove = true, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["139457895487319"] = { name = "Double Up:DoubleUp2FlintlockFeint", kind = "Skill", hitFrac = 0.72, fallbackSec = 0.59, range = 24.0, width = 15.0, lunge = 10.0, aoe = true, action = "Dodge", isSkill = true, precision = true },
                    ["73234495185313"] = { name = "Double Up:DoubleUp2Rifle", kind = "Skill", hitFrac = 0.74, fallbackSec = 0.69, range = 70.0, width = 8.0, lunge = 2.0, multiHits = 2, multiInterval = 0.217, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["74182168906292"] = { name = "Bang:Bang Flintlock", kind = "Skill", hitFrac = 0.62, fallbackSec = 0.52, range = 55.0, width = 6.5, lunge = 2.0, projVel = 200, aoe = false, action = "Block", isSkill = true, isProjCast = true, precision = true },
                    ["119596117344915"] = { name = "Bang:Bang Rifle", kind = "Skill", hitFrac = 0.62, fallbackSec = 0.54, range = 75.0, width = 6.5, lunge = 2.0, projVel = 200, aoe = false, action = "Block", isSkill = true, isProjCast = true, precision = true },
                    ["135366546650516"] = { name = "Bomb Dial:BombDial", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.40, range = 22.0, width = 8.5, lunge = 12.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["113805126928903"] = { name = "Bomb Dial:BombDialParryFlintlock", kind = "Skill", hitFrac = 0.62, fallbackSec = 0.49, range = 55.0, width = 8.0, lunge = 2.0, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["94415450504791"] = { name = "Bomb Dial:BombDialParryRifle", kind = "Skill", hitFrac = 0.62, fallbackSec = 0.49, range = 75.0, width = 8.0, lunge = 2.0, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["88869435737457"] = { name = "Black Leg:Party Table", kind = "Skill", hitFrac = 0.165, fallbackSec = 0.18, range = 13.5, width = 12.0, lunge = 3.0, aoe = true, action = "Block", isSkill = true, multiHits = 9, multiInterval = 0.115, precision = true },
                    ["135810366723066"] = { name = "Black Leg:Party Table Air", kind = "Skill", hitFrac = 0.165, fallbackSec = 0.18, range = 14.5, width = 9.0, lunge = 4.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, multiHits = 5, multiInterval = 0.115, precision = true },
                    ["94642790430025"] = { name = "Black Leg:Collier", kind = "Skill", hitFrac = 0.165, fallbackSec = 0.20, range = 18.0, width = 8.5, lunge = 10.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["100585030076586"] = { name = "Black Leg:Collier Air", kind = "Skill", hitFrac = 0.22, fallbackSec = 0.26, range = 18.5, width = 10.0, lunge = 10.0, isDashMove = true, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["85843662534443"] = { name = "Black Leg:Diable Jambe", kind = "Skill", hitFrac = 0.18, fallbackSec = 0.20, range = 13.5, width = 10.0, lunge = 3.5, aoe = true, action = "Block", isSkill = true, multiHits = 5, multiInterval = 0.14, precision = true },
                    ["115345059888940"] = { name = "Black Leg:Spectre", kind = "Skill", hitFrac = 0.16, fallbackSec = 0.18, range = 15.0, width = 10.5, lunge = 5.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, multiHits = 7, multiInterval = 0.143, precision = true },
                    ["124448341813436"] = { name = "Boxing:Dempsey Roll", kind = "Skill", hitFrac = 0.36, fallbackSec = 0.28, range = 16.0, width = 9.0, lunge = 8.0, isDashMove = true, aoe = true, action = "Block", isSkill = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["127976928692491"] = { name = "Boxing:Flash Blitz Barrage", kind = "Skill", hitFrac = 0.22, fallbackSec = 0.24, range = 13.5, width = 7.5, lunge = 4.0, isDashMove = false, aoe = false, action = "Block", isSkill = true, multiHits = 5, multiInterval = 0.14, precision = true },
                    ["73164665936404"] = { name = "Boxing:Flash Blitz Right Overhand", kind = "Skill", hitFrac = 0.46, fallbackSec = 0.40, range = 12.5, width = 7.5, lunge = 4.5, isDashMove = false, aoe = false, action = "Block", isSkill = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["88173059876227"] = { name = "Boxing:Gazelle Punch", kind = "Skill", hitFrac = 0.40, fallbackSec = 0.36, range = 18.0, width = 7.8, lunge = 9.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["136403733997275"] = { name = "Boxing:Liver Shot", kind = "Skill", hitFrac = 0.38, fallbackSec = 0.30, range = 13.0, width = 6.5, lunge = 5.5, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["88856899126021"] = { name = "Boxing:Phantom Hook Forward Hook", kind = "Skill", hitFrac = 0.40, fallbackSec = 0.36, range = 24.0, width = 8.5, lunge = 12.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["102019753147304"] = { name = "Boxing:Phantom Hook Uppercut", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.36, range = 12.5, width = 7.5, lunge = 4.0, isDashMove = false, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["100016241998787"] = { name = "Fishman Karate:Ocean's Ougi", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.37, range = 21.5, width = 20.0, lunge = 2.0, isChargeSkill = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["97801577331501"] = { name = "Fishman Karate:Rising Water", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.36, range = 16.0, width = 8.5, lunge = 3.5, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["134949680718339"] = { name = "Fishman Karate:Thousand-Tile Fist", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.36, range = 20.0, width = 7.0, lunge = 6.5, isDashMove = true, isChargeSkill = true, aoe = false, action = "Block", isSkill = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["89205705796019"] = { name = "Fishman Karate:Water Bullets", kind = "Skill", hitFrac = 0.40, fallbackSec = 0.36, range = 30.0, width = 5.5, lunge = 1.5, projVel = 120, isProjCast = true, aoe = false, action = "Block", isSkill = true, multiHits = 3, multiInterval = 0.12, precision = true },
                    ["113577047957371"] = { name = "Muay Thai:Horizon Point Clinch", kind = "Skill", hitFrac = 0.38, fallbackSec = 0.32, range = 12.0, width = 7.0, lunge = 4.5, isDashMove = true, aoe = false, action = "Dodge", isSkill = true, precision = true },
                    ["138119293181476"] = { name = "Muay Thai:Horizon Point Knee", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.34, range = 10.0, width = 6.5, lunge = 2.0, isDashMove = false, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["135034353846080"] = { name = "Muay Thai:Horizon Point A", kind = "Skill", hitFrac = 0.40, fallbackSec = 0.35, range = 13.5, width = 10.5, lunge = 4.0, isDashMove = false, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["117741650963872"] = { name = "Muay Thai:Horizon Point D", kind = "Skill", hitFrac = 0.40, fallbackSec = 0.35, range = 13.5, width = 10.5, lunge = 4.0, isDashMove = false, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["77946358068013"] = { name = "Muay Thai:Origin", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.28, range = 16.0, width = 7.0, lunge = 1.5, projVel = 110, isProjCast = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["135513289157062"] = { name = "Muay Thai:Origin Explode", kind = "Skill", hitFrac = 0.38, fallbackSec = 0.32, range = 26.0, width = 14.0, lunge = 0.0, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["126442479343924"] = { name = "Muay Thai:Southwest Strike", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.38, range = 15.0, width = 9.0, lunge = 6.0, isDashMove = true, isChargeSkill = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["98278717337788"] = { name = "Muay Thai:Wayfinder", kind = "Skill", hitFrac = 0.34, fallbackSec = 0.32, range = 36.0, width = 9.0, lunge = 18.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["121086211665359"] = { name = "Rokushiki:Rankyaku", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.38, range = 18.0, width = 8.0, lunge = 2.0, projVel = 140, isChargeSkill = true, deferToProjWhenCharged = true, isProjCast = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["82002716142079"] = { name = "Rokushiki:Rankyaku Aerial", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.38, range = 20.0, width = 10.0, lunge = 2.0, projVel = 140, isChargeSkill = true, deferToProjWhenCharged = true, isProjCast = true, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["76732610366627"] = { name = "Rokushiki:SnakebiteHit/RankyakuSoruStep", kind = "Skill", hitFrac = 0.28, fallbackSec = 0.20, range = 20.0, width = 8.5, lunge = 10.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["123885318872543"] = { name = "Rokushiki:Snakebite Startup", kind = "Skill", hitFrac = 0.48, fallbackSec = 0.38, range = 32.0, width = 9.0, lunge = 16.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["104794019190261"] = { name = "Rokushiki:Rokuogan", kind = "Skill", hitFrac = 0.38, fallbackSec = 0.36, range = 26.0, width = 9.5, lunge = 14.0, isDashMove = true, aoe = true, action = "Dodge", isSkill = true, multiHits = 2, multiInterval = 0.45, precision = true },
                    ["74296766920649"] = { name = "Ryusoken:Dragon Breath", kind = "Skill", hitFrac = 0.38, fallbackSec = 0.40, range = 24.0, width = 18.0, lunge = 1.0, isChargeSkill = true, aoe = true, action = "Block", isSkill = true, multiHits = 4, multiInterval = 0.32, precision = true },
                    ["129812766379269"] = { name = "Ryusoken:Dragon Claw", kind = "Skill", hitFrac = 0.46, fallbackSec = 0.42, range = 16.0, width = 8.5, lunge = 6.5, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["96003070284895"] = { name = "Ryusoken:Dragon Claw Aerial", kind = "Skill", hitFrac = 0.50, fallbackSec = 0.52, range = 22.0, width = 14.0, lunge = 10.0, isDashMove = true, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["84698442856009"] = { name = "Ryusoken:Dragon Crush Grab", kind = "Skill", hitFrac = 0.38, fallbackSec = 0.34, range = 14.0, width = 7.5, lunge = 5.0, isDashMove = true, aoe = false, action = "Dodge", isSkill = true, precision = true },
                    ["84458992617120"] = { name = "Ryusoken:Dragon Crush Slam", kind = "Skill", hitFrac = 0.50, fallbackSec = 0.48, range = 16.0, width = 14.0, lunge = 2.0, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["100355907439840"] = { name = "Ryusoken:Dragon Flight Snatch", kind = "Skill", hitFrac = 0.38, fallbackSec = 0.36, range = 22.0, width = 9.0, lunge = 12.0, isDashMove = true, aoe = false, action = "Dodge", isSkill = true, precision = true },
                    ["139320817436740"] = { name = "Ryusoken:Dragon Flight Impact", kind = "Skill", hitFrac = 0.48, fallbackSec = 0.44, range = 16.0, width = 14.0, lunge = 4.0, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["85385005100089"] = { name = "Armament:Internal Destruction (Fist)", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.36, range = 15.0, width = 7.5, lunge = 7.5, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["90571704527737"] = { name = "Armament:Internal Destruction (Leg)", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.36, range = 15.5, width = 7.5, lunge = 7.5, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["93901872987991"] = { name = "Armament:Internal Destruction (Sword)", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.38, range = 16.5, width = 8.2, lunge = 8.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["132226274213458"] = { name = "Armament:Internal Destruction (Two Sword)", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.38, range = 16.5, width = 8.5, lunge = 8.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["94170213123205"] = { name = "Armament:Internal Destruction (Bisento)", kind = "Skill", hitFrac = 0.46, fallbackSec = 0.42, range = 18.5, width = 9.0, lunge = 8.5, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["97315993705786"] = { name = "Armament:Internal Destruction (Flintlock)", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.38, range = 18.0, width = 7.5, lunge = 8.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["127166815953209"] = { name = "Armament:Internal Destruction (Rifle)", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.38, range = 18.0, width = 7.5, lunge = 8.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["109605251147991"] = { name = "Armament/Mink:Discharge", kind = "Skill", hitFrac = 0.38, fallbackSec = 0.32, range = 18.0, width = 18.0, lunge = 1.0, isDashMove = false, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["129310347010554"] = { name = "Observation:Future Sight Counter", kind = "Skill", hitFrac = 0.34, fallbackSec = 0.26, range = 24.0, width = 10.0, lunge = 12.0, isDashMove = true, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["89375855739227"] = { name = "Observation:Presence Touch", kind = "Skill", hitFrac = 0.40, fallbackSec = 0.34, range = 12.0, width = 7.0, lunge = 3.5, isDashMove = false, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["73182650219147"] = { name = "Observation:Shatter", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.38, range = 14.0, width = 8.0, lunge = 3.0, isDashMove = false, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["134740688999402"] = { name = "Conqueror:Spirit Domination", kind = "Skill", hitFrac = 0.40, fallbackSec = 0.38, range = 48.0, width = 48.0, lunge = 0.0, isChargeSkill = true, aoe = true, action = "Dodge", isSkill = true, precision = true },
                    ["98158761185562"] = { name = "Conqueror:Conqueror Will", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.38, range = 26.0, width = 26.0, lunge = 0.0, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["112755180491894"] = { name = "Core:GeppoCounter", kind = "Skill", hitFrac = 0.72, fallbackSec = 0.52, range = 60.0, width = 12.0, lunge = 30.0, isDashMove = true, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["135863072649277"] = { name = "Core:GeppoCounterKick", kind = "Skill", hitFrac = 0.36, fallbackSec = 0.22, range = 15.0, width = 10.0, lunge = 5.0, isDashMove = true, aoe = true, action = "Block", isSkill = true, precision = true },
                }
                for idStr, info in pairs(tbl) do registerAnim(idStr, info, true) end
            end

            -- Part 3: Devil Fruits (Logia, Tremor, Paramecia) & 5 Races (132 AnimIDs)
            local function registerOverridesPart3()
                local tbl = {
                    ["130573545447950"] = { name = "Flame:Rocket Punch", kind = "Skill", hitFrac = 0.40, fallbackSec = 0.35, range = 16.0, width = 6.5, lunge = 12.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["88016865476685"] = { name = "Flame:Charged Fire Fist", kind = "Skill", hitFrac = 0.45, fallbackSec = 0.42, range = 55.0, width = 8.0, lunge = 2.0, projVel = 220, isChargeSkill = true, aoe = false, action = "Block", isSkill = true, isProjCast = true, precision = true },
                    ["108668474428096"] = { name = "Flame:Meteor Fist", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.40, range = 28.0, width = 8.5, lunge = 12.0, projVel = 220, isDashMove = true, isChargeSkill = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["89310661924607"] = { name = "Flame:Flame Higan", kind = "Skill", hitFrac = 0.32, fallbackSec = 0.35, range = 22.0, width = 6.0, lunge = 2.0, projVel = 140, isChargeSkill = true, multiHits = 5, multiInterval = 0.12, aoe = false, action = "Block", isSkill = true, isProjCast = true, precision = true },
                    ["74079901145978"] = { name = "Flame:Hibashira", kind = "Skill", hitFrac = 0.35, fallbackSec = 0.35, range = 19.0, width = 10.0, lunge = 2.0, multiHits = 2, multiInterval = 0.15, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["110001902137208"] = { name = "Flame:Jujika", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.35, range = 11.5, width = 8.5, lunge = 3.0, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["127534823530383"] = { name = "Flame:Enjomo", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.35, range = 26.0, width = 26.0, lunge = 0, isChargeSkill = true, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["132440292280976"] = { name = "Flame:Hotarubi", kind = "Skill", hitFrac = 0.48, fallbackSec = 0.52, range = 36.0, width = 16.0, lunge = 0, isChargeSkill = true, multiHits = 3, multiInterval = 0.16, aoe = false, action = "Block", isSkill = true, isProjCast = true, precision = true },
                    ["74873080977732"] = { name = "Flame:Hidaruma", kind = "Skill", hitFrac = 0.38, fallbackSec = 0.30, range = 40.0, width = 40.0, lunge = 0, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["113740938407349"] = { name = "Flame:Entei", kind = "Skill", hitFrac = 0.52, fallbackSec = 0.55, range = 32.0, width = 28.0, lunge = 0, projVel = 80, isChargeSkill = true, deferToProjWhenCharged = true, aoe = true, action = "Dodge", isSkill = true, isProjCast = true, precision = true },
                    ["120095315883043"] = { name = "Flame:Fire Fist (Legacy)", kind = "Skill", hitFrac = 0.45, fallbackSec = 0.40, range = 20.0, width = 10.0, lunge = 2.0, projVel = 70, aoe = false, action = "Block", isSkill = true, isProjCast = true, precision = true },
                    ["126443624158752"] = { name = "Flame:Higan (Legacy)", kind = "Skill", hitFrac = 0.30, fallbackSec = 0.38, range = 24.0, width = 7.5, lunge = 2.0, projVel = 140, multiHits = 5, multiInterval = 0.14, aoe = false, action = "Block", isSkill = true, isProjCast = true, precision = true },
                    ["81756873103932"] = { name = "Flame:Fire Ring", kind = "Skill", hitFrac = 0.46, fallbackSec = 0.48, range = 31.0, width = 31.0, lunge = 0, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["72280288620799"] = { name = "Flame:Fire Whirls", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.433, range = 24.0, width = 18.0, lunge = 2.0, multiHits = 5, multiInterval = 0.31, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["107815797045158"] = { name = "Flame:Fireflies", kind = "Skill", hitFrac = 0.45, fallbackSec = 0.42, range = 16.0, width = 10.0, lunge = 2.0, deferToProjWhenCharged = true, aoe = false, action = "Block", isSkill = true, isProjCast = true, precision = true },
                    ["74186249371259"] = { name = "Flame:Flame Emperor", kind = "Skill", hitFrac = 0.50, fallbackSec = 0.50, range = 24.0, width = 20.0, lunge = 0, projVel = 70, isChargeSkill = true, deferToProjWhenCharged = true, aoe = true, action = "Dodge", isSkill = true, isProjCast = true, precision = true },
                    ["74146122891415"] = { name = "Flame:Flame Pillar", kind = "Skill", hitFrac = 0.45, fallbackSec = 0.45, range = 18.0, width = 14.0, lunge = 0, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["73958188748182"] = { name = "Flame:Flame Uppercut", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.38, range = 12.0, width = 7.5, lunge = 4.5, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["105811221238057"] = { name = "Ice:Skate Punch", kind = "Skill", hitFrac = 0.38, fallbackSec = 0.30, range = 17.5, width = 6.5, lunge = 13.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["129343574998927"] = { name = "Ice:Shoulder Ram", kind = "Skill", hitFrac = 0.36, fallbackSec = 0.24, range = 14.0, width = 7.5, lunge = 9.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["82727620149223"] = { name = "Ice:Ice Spike", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.35, range = 22.0, width = 10.0, lunge = 16.0, isDashMove = true, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["139919958994151"] = { name = "Ice:Ice Saber", kind = "Skill", hitFrac = 0.28, fallbackSec = 0.30, range = 12.0, width = 8.0, lunge = 4.0, isDashMove = true, multiHits = 3, multiInterval = 0.22, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["104286744335972"] = { name = "Ice:Ice Eruption", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.38, range = 28.5, width = 9.5, lunge = 2.0, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["108374861429757"] = { name = "Ice:Ice Age", kind = "Skill", hitFrac = 0.45, fallbackSec = 0.38, range = 36.0, width = 36.0, lunge = 0, isChargeSkill = true, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["96595415259062"] = { name = "Ice:Ice Ball 1", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.35, range = 16.0, width = 8.0, lunge = 1.5, projVel = 80, aoe = false, action = "Block", isSkill = true, isProjCast = true, precision = true },
                    ["87887926327759"] = { name = "Ice:Ice Ball 2", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.35, range = 16.0, width = 8.0, lunge = 1.5, projVel = 80, aoe = false, action = "Block", isSkill = true, isProjCast = true, precision = true },
                    ["97901747666268"] = { name = "Ice:Ice Ball 3", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.35, range = 16.0, width = 8.0, lunge = 1.5, projVel = 80, aoe = false, action = "Block", isSkill = true, isProjCast = true, precision = true },
                    ["113259786135514"] = { name = "Ice:Pheasant Beak", kind = "Skill", hitFrac = 0.46, fallbackSec = 0.40, range = 16.0, width = 9.0, lunge = 1.5, projVel = 80, isChargeSkill = true, deferToProjWhenCharged = true, aoe = false, action = "Block", isSkill = true, isProjCast = true, precision = true },
                    ["81994715978778"] = { name = "Ice:Ice Prison", kind = "Skill", hitFrac = 0.40, fallbackSec = 0.35, range = 14.0, width = 12.0, lunge = 3.0, aoe = true, action = "Dodge", isSkill = true, precision = true },
                    ["81917074292446"] = { name = "Ice:Ice Time Capsule", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.38, range = 31.0, width = 31.0, lunge = 0, multiHits = 2, multiInterval = 0.35, aoe = true, action = "Dodge", isSkill = true, precision = true },
                    ["129069077318366"] = { name = "Ice:Freeze", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.42, range = 18.0, width = 18.0, lunge = 0, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["116261226665512"] = { name = "Ice:Legacy Ice Age", kind = "Skill", hitFrac = 0.46, fallbackSec = 0.48, range = 34.0, width = 34.0, lunge = 0, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["80375402904564"] = { name = "Ice:Legacy Ice Eruption", kind = "Skill", hitFrac = 0.46, fallbackSec = 0.44, range = 30.0, width = 14.0, lunge = 1.5, isChargeSkill = true, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["128094350772212"] = { name = "Ice:Legacy Pheasant Beak", kind = "Skill", hitFrac = 0.46, fallbackSec = 0.42, range = 16.0, width = 10.5, lunge = 1.5, projVel = 80, aoe = false, action = "Block", isSkill = true, isProjCast = true, precision = true },
                    ["124033100581703"] = { name = "Light:Light-Speed Kick", kind = "Skill", hitFrac = 0.34, fallbackSec = 0.34, range = 42.0, width = 9.0, lunge = 24.0, isDashMove = true, isChargeSkill = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["116201943112279"] = { name = "Light:Comet", kind = "Skill", hitFrac = 0.36, fallbackSec = 0.34, range = 30.0, width = 12.0, lunge = 18.0, isDashMove = true, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["79655084474419"] = { name = "Light:Ricochet", kind = "Skill", hitFrac = 0.28, fallbackSec = 0.22, range = 28.0, width = 9.0, lunge = 18.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["94096972776459"] = { name = "Light:Flash Point", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.36, range = 20.0, width = 14.0, lunge = 1.0, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["137553887469664"] = { name = "Light:Light Beam", kind = "Skill", hitFrac = 0.45, fallbackSec = 0.40, range = 65.0, width = 7.5, lunge = 0, isChargeSkill = true, aoe = false, action = "Block", isSkill = true, isProjCast = false, precision = true },
                    ["89746095633384"] = { name = "Light:Yata no Kagami", kind = "Skill", hitFrac = 0.58, fallbackSec = 0.58, range = 36.0, width = 12.0, lunge = 24.0, isDashMove = true, isChargeSkill = true, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["130378283801012"] = { name = "Light:Yasakani no Magatama", kind = "Skill", hitFrac = 0.24, fallbackSec = 0.28, range = 36.0, width = 11.0, lunge = 14.0, projVel = 200, isDashMove = true, multiHits = 6, multiInterval = 0.14, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["116289032273183"] = { name = "Light:Iai Flash", kind = "Skill", hitFrac = 0.30, fallbackSec = 0.30, range = 36.0, width = 10.0, lunge = 24.0, isDashMove = true, isChargeSkill = true, multiHits = 2, multiInterval = 0.25, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["97588416600828"] = { name = "Light:Return Cut", kind = "Skill", hitFrac = 0.26, fallbackSec = 0.24, range = 34.0, width = 10.0, lunge = 22.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["80065637568643"] = { name = "Light:Thousand Light Cuts", kind = "Skill", hitFrac = 0.22, fallbackSec = 0.26, range = 18.0, width = 9.0, lunge = 9.0, isDashMove = true, multiHits = 6, multiInterval = 0.15, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["92467352646590"] = { name = "Light:Light Crescent", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.38, range = 48.0, width = 12.5, lunge = 2.0, projVel = 140, isChargeSkill = true, aoe = false, action = "Block", isSkill = true, isProjCast = false, precision = true },
                    ["81680296511181"] = { name = "Light:Murakumo Sheathe", kind = "Skill", hitFrac = 0.62, fallbackSec = 0.60, range = 18.5, width = 18.5, lunge = 0, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["138878713436175"] = { name = "Light:Yasakani Clones", kind = "Skill", hitFrac = 0.32, fallbackSec = 0.30, range = 26.0, width = 12.0, lunge = 14.0, isDashMove = true, multiHits = 2, multiInterval = 0.18, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["133280868361022"] = { name = "Light:Amaterasu Stage 1", kind = "Skill", hitFrac = 0.48, fallbackSec = 0.46, range = 24.0, width = 20.0, lunge = 12.0, isDashMove = true, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["85634813035074"] = { name = "Light:Amaterasu Stage 2", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.40, range = 20.0, width = 10.0, lunge = 2.0, projVel = 150, aoe = false, action = "Block", isSkill = true, isProjCast = true, precision = true },
                    ["103009581975559"] = { name = "Light:Divine Rain", kind = "Skill", hitFrac = 0.46, fallbackSec = 0.48, range = 14.0, width = 10.0, lunge = 0, projVel = 150, deferToProjWhenCharged = true, aoe = false, action = "Block", isSkill = true, isProjCast = true, precision = true },
                    ["121382264500583"] = { name = "Light:Light Prison", kind = "Skill", hitFrac = 0.48, fallbackSec = 0.48, range = 20.0, width = 20.0, lunge = 0, aoe = true, action = "Dodge", isSkill = true, precision = true },
                    ["116358997953977"] = { name = "Light:Sacred Jewel", kind = "Skill", hitFrac = 0.32, fallbackSec = 0.40, range = 18.0, width = 10.0, lunge = 0, projVel = 200, deferToProjWhenCharged = true, multiHits = 5, multiInterval = 0.14, aoe = false, action = "Block", isSkill = true, isProjCast = true, precision = true },
                    ["131812609579196"] = { name = "Light:Sacred Mirror Beam", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.38, range = 20.0, width = 8.0, lunge = 0, projVel = 200, aoe = false, action = "Block", isSkill = true, isProjCast = true, precision = true },
                    ["119523174261600"] = { name = "Light:Sacred Mirror Kick", kind = "Skill", hitFrac = 0.34, fallbackSec = 0.26, range = 26.0, width = 11.0, lunge = 14.0, isDashMove = true, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["83451173492212"] = { name = "Tremor:Gekishin", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.35, range = 14.5, width = 7.0, lunge = 10.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["120770746557509"] = { name = "Tremor:Kaishin", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.38, range = 44.5, width = 16.5, lunge = 4.0, isChargeSkill = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["71072311741428"] = { name = "Tremor:Quake Hammer", kind = "Skill", hitFrac = 0.40, fallbackSec = 0.32, range = 24.0, width = 10.0, lunge = 16.0, isDashMove = true, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["75219409330122"] = { name = "Tremor:Helmet Splitter Grab", kind = "Skill", hitFrac = 0.48, fallbackSec = 0.417, range = 14.0, width = 7.5, lunge = 8.0, isDashMove = true, aoe = false, action = "Dodge", isSkill = true, precision = true },
                    ["128949317121783"] = { name = "Tremor:Kabutowari Smash", kind = "Skill", hitFrac = 0.46, fallbackSec = 0.35, range = 12.0, width = 9.0, lunge = 3.0, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["108209145685767"] = { name = "Tremor:Tremor Wave", kind = "Skill", hitFrac = 0.54, fallbackSec = 0.35, range = 11.5, width = 11.5, lunge = 0, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["84882108242262"] = { name = "Tremor:Sea Quake", kind = "Skill", hitFrac = 0.86, fallbackSec = 1.05, range = 60.0, width = 60.0, lunge = 0, projVel = 30, isChargeSkill = true, deferToProjWhenCharged = true, aoe = true, action = "Dodge", isSkill = true, isProjCast = true, precision = true },
                    ["82596115744180"] = { name = "Tremor:Shima Yurashi", kind = "Skill", hitFrac = 0.46, fallbackSec = 0.40, range = 40.5, width = 40.5, lunge = 0, isChargeSkill = true, aoe = true, action = "Dodge", isSkill = true, precision = true },
                    ["102674284735105"] = { name = "Tremor:Shake the World", kind = "Skill", hitFrac = 0.56, fallbackSec = 0.40, range = 29.0, width = 29.0, lunge = 0, isChargeSkill = true, aoe = true, action = "Dodge", isSkill = true, precision = true },
                    ["105711557311288"] = { name = "Tremor:Bedrock Burst", kind = "Skill", hitFrac = 0.36, fallbackSec = 0.28, range = 11.5, width = 11.5, lunge = 0, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["71541555707493"] = { name = "Tremor:Legacy Helmet Splitter 2", kind = "Skill", hitFrac = 0.40, fallbackSec = 1.30, range = 12.0, width = 12.0, lunge = 0, multiHits = 2, multiInterval = 1.78, aoe = true, action = "Dodge", isSkill = true, precision = true },
                    ["75945586081505"] = { name = "Tremor:Legacy Shake the World", kind = "Skill", hitFrac = 0.55, fallbackSec = 0.85, range = 30.0, width = 30.0, lunge = 0, aoe = true, action = "Dodge", isSkill = true, precision = true },
                    ["118959679983167"] = { name = "Tremor:Legacy Tremor Wave", kind = "Skill", hitFrac = 0.48, fallbackSec = 0.44, range = 16.0, width = 16.0, lunge = 0, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["135586080474481"] = { name = "Tremor:Tremor Crush", kind = "Skill", hitFrac = 0.45, fallbackSec = 0.42, range = 16.0, width = 14.0, lunge = 2.0, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["111636306416993"] = { name = "Rubber:Pistol", kind = "Skill", hitFrac = 0.46, fallbackSec = 0.36, range = 36.0, width = 7.5, lunge = 3.0, projVel = 140, aoe = false, action = "Block", isSkill = true, isProjCast = true, isDashMove = false, isChargeSkill = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["137994454853793"] = { name = "Rubber:Rocket Recast", kind = "Skill", hitFrac = 0.34, fallbackSec = 0.28, range = 34.0, width = 8.5, lunge = 22.0, aoe = false, action = "Block", isSkill = true, isProjCast = false, isDashMove = true, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["83114941569285"] = { name = "Rubber:Snatch", kind = "Skill", hitFrac = 0.38, fallbackSec = 0.28, range = 28.0, width = 7.0, lunge = 3.0, aoe = false, action = "Dodge", isSkill = true, isProjCast = false, isDashMove = false, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["120895137053230"] = { name = "Rubber:Gatling", kind = "Skill", hitFrac = 0.24, fallbackSec = 0.26, range = 22.0, width = 10.0, lunge = 3.0, aoe = false, action = "Block", isSkill = true, isProjCast = false, isDashMove = false, isChargeSkill = false, multiHits = 7, multiInterval = 0.16, precision = true },
                    ["99160137173780"] = { name = "Rubber:Bazooka", kind = "Skill", hitFrac = 0.50, fallbackSec = 0.44, range = 24.0, width = 10.5, lunge = 6.0, aoe = true, action = "Block", isSkill = true, isProjCast = false, isDashMove = false, isChargeSkill = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["124678771083491"] = { name = "String:Bullet String", kind = "Skill", hitFrac = 0.359, fallbackSec = 0.383, range = 55.0, width = 6.5, lunge = 2.0, projVel = 200, aoe = false, action = "Block", isSkill = true, isProjCast = true, isDashMove = false, isChargeSkill = false, multiHits = 3, multiInterval = 0.29, precision = true },
                    ["101217492139531"] = { name = "String:Parasite", kind = "Skill", hitFrac = 0.800, fallbackSec = 0.52, range = 45.0, width = 12.0, lunge = 2.0, aoe = true, action = "Dodge", isSkill = true, isProjCast = false, isDashMove = false, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["109099410142857"] = { name = "String:Overheat", kind = "Skill", hitFrac = 0.800, fallbackSec = 0.40, range = 26.0, width = 20.0, lunge = 2.5, aoe = true, action = "Block", isSkill = true, isProjCast = false, isDashMove = false, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["83993155980847"] = { name = "String:Five Color String", kind = "Skill", hitFrac = 0.766, fallbackSec = 0.383, range = 25.0, width = 14.0, lunge = 9.0, aoe = false, action = "Dodge", isSkill = true, isProjCast = false, isDashMove = true, isChargeSkill = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["127501657500225"] = { name = "String:Birdcage/Reel", kind = "Skill", hitFrac = 0.786, fallbackSec = 0.367, range = 45.0, width = 18.0, lunge = 2.0, aoe = true, action = "Block", isSkill = true, isProjCast = false, isDashMove = false, isChargeSkill = false, multiHits = 7, multiInterval = 0.30, precision = true },
                    ["133422182084958"] = { name = "Surgeon:Counter Shock", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.36, range = 16.0, width = 12.0, lunge = 12.0, aoe = true, action = "Block", isSkill = true, isProjCast = false, isDashMove = true, isChargeSkill = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["100062400167877"] = { name = "Surgeon:Amputate", kind = "Skill", hitFrac = 0.48, fallbackSec = 0.38, range = 60.0, width = 16.0, lunge = 2.0, projVel = 200, aoe = false, action = "Dodge", isSkill = true, isProjCast = true, isDashMove = false, isChargeSkill = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["127066885909969"] = { name = "Surgeon:Takt", kind = "Skill", hitFrac = 0.46, fallbackSec = 0.34, range = 20.0, width = 15.0, lunge = 2.0, aoe = true, action = "Dodge", isSkill = true, isProjCast = false, isDashMove = false, isChargeSkill = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["119845873013594"] = { name = "Surgeon:Gamma Knife", kind = "Skill", hitFrac = 0.793, fallbackSec = 0.70, range = 22.0, width = 12.0, lunge = 18.0, aoe = true, action = "Dodge", isSkill = true, isProjCast = false, isDashMove = true, isChargeSkill = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["100813070938667"] = { name = "Barrier:Wall", kind = "Skill", hitFrac = 0.766, fallbackSec = 0.383, range = 12.0, width = 12.0, lunge = 2.0, aoe = false, action = "Dodge", isSkill = true, isProjCast = false, isDashMove = false, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["82720079212321"] = { name = "Barrier:Barrier Crash", kind = "Skill", hitFrac = 0.766, fallbackSec = 0.383, range = 26.0, width = 8.5, lunge = 24.5, aoe = false, action = "Block", isSkill = true, isProjCast = false, isDashMove = true, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["95645942492228"] = { name = "Barrier:Barrier Ball", kind = "Skill", hitFrac = 0.600, fallbackSec = 0.35, range = 24.0, width = 24.0, lunge = 1.0, aoe = true, action = "Dodge", isSkill = true, isProjCast = false, isDashMove = false, isChargeSkill = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["117404668588465"] = { name = "Bomb:Nose Fancy Cannon", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.38, range = 19.5, width = 11.0, lunge = 2.0, aoe = false, action = "Block", isSkill = true, isProjCast = false, isDashMove = false, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["84540289869429"] = { name = "Bomb:Bomb Touch", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.34, range = 11.0, width = 7.5, lunge = 4.5, isDashMove = true, aoe = false, action = "Dodge", isSkill = true, precision = true },
                    ["72242431572662"] = { name = "Bomb:Kick Bomb", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.36, range = 16.0, width = 10.0, lunge = 6.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["124956557172215"] = { name = "Bomb:Breeze Breath Bomb", kind = "Skill", hitFrac = 0.45, fallbackSec = 0.38, range = 52.0, width = 12.0, lunge = 1.5, projVel = 75, aoe = false, action = "Block", isSkill = true, isProjCast = true, precision = true },
                    ["111933184671641"] = { name = "Bomb:Body Bomb", kind = "Skill", hitFrac = 0.48, fallbackSec = 0.42, range = 22.0, width = 22.0, lunge = 1.0, aoe = true, action = "Block", isSkill = true, isChargeSkill = true, precision = true },
                    ["103103351296089"] = { name = "Human:Boomerang", kind = "Skill", hitFrac = 0.738, fallbackSec = 0.517, range = 42.0, width = 6.5, lunge = 2.0, projVel = 60, aoe = false, action = "Block", isSkill = true, isProjCast = true, isDashMove = false, isChargeSkill = true, deferToProjWhenCharged = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["79009165975413"] = { name = "Human:Pocket Sand", kind = "Skill", hitFrac = 0.48, fallbackSec = 0.36, range = 23.0, width = 16.0, lunge = 2.0, aoe = false, action = "Block", isSkill = true, isProjCast = false, isDashMove = false, isChargeSkill = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["106116431507115"] = { name = "Human:Grappling Hook", kind = "Skill", hitFrac = 0.732, fallbackSec = 0.50, range = 45.0, width = 7.0, lunge = 2.0, aoe = false, action = "Dodge", isSkill = true, isProjCast = false, isDashMove = false, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["138106525426593"] = { name = "Human:Grapple Reel", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.32, range = 30.0, width = 8.0, lunge = 18.0, aoe = false, action = "Dodge", isSkill = true, isProjCast = false, isDashMove = true, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["105912314397076"] = { name = "Human:Balloon Tie", kind = "Skill", hitFrac = 0.786, fallbackSec = 0.367, range = 12.5, width = 8.0, lunge = 3.0, aoe = false, action = "Dodge", isSkill = true, isProjCast = false, isDashMove = false, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["73287110003812"] = { name = "Human:Dice Throw", kind = "Skill", hitFrac = 0.786, fallbackSec = 0.367, range = 13.5, width = 6.0, lunge = 2.0, aoe = false, action = "Block", isSkill = true, isProjCast = false, isDashMove = false, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["110667040188870"] = { name = "Fishman:Water Spit", kind = "Skill", hitFrac = 0.52, fallbackSec = 0.367, range = 55.0, width = 7.5, lunge = 1.5, projVel = 120, aoe = false, action = "Block", isSkill = true, isProjCast = true, isDashMove = false, isChargeSkill = true, deferToProjWhenCharged = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["114437406298488"] = { name = "Fishman:Bubble Bat", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.367, range = 36.0, width = 8.0, lunge = 1.5, projVel = 70, aoe = false, action = "Block", isSkill = true, isProjCast = true, isDashMove = false, isChargeSkill = false, multiHits = 3, multiInterval = 0.133, precision = true },
                    ["76150324335047"] = { name = "Fishman:Bubble Banquet", kind = "Skill", hitFrac = 0.38, fallbackSec = 0.367, range = 13.5, width = 13.5, lunge = 2.0, aoe = true, action = "Dodge", isSkill = true, isProjCast = false, isDashMove = false, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["78966154202069"] = { name = "Fishman:Whirlpool", kind = "Skill", hitFrac = 0.34, fallbackSec = 0.32, range = 13.5, width = 13.5, lunge = 2.0, aoe = true, action = "Dodge", isSkill = true, isProjCast = false, isDashMove = false, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["117385066196534"] = { name = "Fishman:Flowing Water", kind = "Skill", hitFrac = 0.48, fallbackSec = 0.367, range = 28.0, width = 16.0, lunge = 18.0, aoe = false, action = "Block", isSkill = true, isProjCast = false, isDashMove = true, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["128967555776218"] = { name = "Fishman:Breaker", kind = "Skill", hitFrac = 0.48, fallbackSec = 0.367, range = 30.0, width = 16.0, lunge = 20.0, aoe = false, action = "Block", isSkill = true, isProjCast = false, isDashMove = true, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["104484747473860"] = { name = "Fishman:Water Surf", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.367, range = 24.0, width = 14.0, lunge = 16.0, aoe = true, action = "Block", isSkill = true, isProjCast = false, isDashMove = true, isChargeSkill = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["132883264994562"] = { name = "Mink:Claw Strike", kind = "Skill", hitFrac = 0.40, fallbackSec = 0.32, range = 14.0, width = 8.0, lunge = 6.5, aoe = false, action = "Block", isSkill = true, isProjCast = false, isDashMove = true, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["131864790524510"] = { name = "Mink:Pounce", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.38, range = 24.0, width = 11.0, lunge = 18.0, aoe = true, action = "Block", isSkill = true, isProjCast = false, isDashMove = true, isChargeSkill = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["132006157065526"] = { name = "Mink:Pounce Barrage", kind = "Skill", hitFrac = 0.24, fallbackSec = 0.26, range = 16.0, width = 8.5, lunge = 8.0, aoe = false, action = "Block", isSkill = true, isProjCast = false, isDashMove = true, isChargeSkill = false, multiHits = 5, multiInterval = 0.16, precision = true },
                    ["92421740337314"] = { name = "Mink:Feral Flurry", kind = "Skill", hitFrac = 0.24, fallbackSec = 0.28, range = 20.0, width = 8.5, lunge = 14.0, aoe = false, action = "Block", isSkill = true, isProjCast = false, isDashMove = true, isChargeSkill = false, multiHits = 5, multiInterval = 0.16, precision = true },
                    ["81298623038282"] = { name = "Mink:Feral Flurry Finisher", kind = "Skill", hitFrac = 0.46, fallbackSec = 0.34, range = 14.0, width = 9.0, lunge = 5.0, aoe = false, action = "Block", isSkill = true, isProjCast = false, isDashMove = true, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["137168333352746"] = { name = "Mink:Tail Sweep", kind = "Skill", hitFrac = 0.52, fallbackSec = 0.50, range = 14.5, width = 14.5, lunge = 2.0, aoe = true, action = "Block", isSkill = true, isProjCast = false, isDashMove = false, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["84909619412414"] = { name = "Mink:War Cry", kind = "Skill", hitFrac = 0.46, fallbackSec = 0.42, range = 18.0, width = 18.0, lunge = 1.0, aoe = true, action = "Block", isSkill = true, isProjCast = false, isDashMove = false, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["90387634406449"] = { name = "Mink:Bristle Answer", kind = "Skill", hitFrac = 0.36, fallbackSec = 0.24, range = 13.0, width = 10.0, lunge = 4.0, aoe = true, action = "Block", isSkill = true, isProjCast = false, isDashMove = false, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["122384765932485"] = { name = "Mink:Moon Hop Stomp", kind = "Skill", hitFrac = 0.46, fallbackSec = 0.38, range = 16.0, width = 16.0, lunge = 8.0, aoe = true, action = "Block", isSkill = true, isProjCast = false, isDashMove = true, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["99860425055821"] = { name = "Mink:Storm Burst", kind = "Skill", hitFrac = 0.46, fallbackSec = 0.42, range = 22.0, width = 22.0, lunge = 2.0, aoe = true, action = "Block", isSkill = true, isProjCast = false, isDashMove = false, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["114004835810073"] = { name = "Mink:Electrical Luna Drop", kind = "Skill", hitFrac = 0.46, fallbackSec = 0.40, range = 22.0, width = 22.0, lunge = 10.0, aoe = true, action = "Block", isSkill = true, isProjCast = false, isDashMove = true, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["134524440637048"] = { name = "Skypiean:Cyclone Drive", kind = "Skill", hitFrac = 0.26, fallbackSec = 0.28, range = 36.0, width = 8.5, lunge = 28.0, aoe = false, action = "Block", isSkill = true, isProjCast = false, isDashMove = true, isChargeSkill = false, multiHits = 4, multiInterval = 0.11, precision = true },
                    ["85706981592953"] = { name = "Skypiean:Feather Volley", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.32, range = 60.0, width = 6.0, lunge = 1.5, projVel = 150, aoe = false, action = "Block", isSkill = true, isProjCast = true, isDashMove = false, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["105120128189975"] = { name = "Skypiean:Feather Rain", kind = "Skill", hitFrac = 0.36, fallbackSec = 0.44, range = 34.0, width = 14.0, lunge = 2.0, aoe = true, action = "Block", isSkill = true, isProjCast = false, isDashMove = false, isChargeSkill = false, multiHits = 6, multiInterval = 0.12, precision = true },
                    ["129267961594781"] = { name = "Skypiean:Plumed Riposte Stab", kind = "Skill", hitFrac = 0.38, fallbackSec = 0.28, range = 14.0, width = 7.5, lunge = 6.0, aoe = false, action = "Block", isSkill = true, isProjCast = false, isDashMove = true, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["125229660737551"] = { name = "Lunarian:Ember Palm", kind = "Skill", hitFrac = 0.30, fallbackSec = 0.26, range = 11.5, width = 8.5, lunge = 3.5, aoe = false, action = "Block", isSkill = true, isProjCast = false, isDashMove = false, isChargeSkill = false, multiHits = 3, multiInterval = 0.18, precision = true },
                    ["99865211695153"] = { name = "Lunarian:Ember Palm Burst", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.32, range = 13.0, width = 10.0, lunge = 3.0, aoe = false, action = "Block", isSkill = true, isProjCast = false, isDashMove = false, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["126333279937978"] = { name = "Lunarian:Sun Palm", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.35, range = 26.0, width = 8.0, lunge = 18.0, aoe = false, action = "Block", isSkill = true, isProjCast = false, isDashMove = true, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["135223767858561"] = { name = "Lunarian:Flare Step", kind = "Skill", hitFrac = 0.38, fallbackSec = 0.32, range = 16.5, width = 7.5, lunge = 14.0, aoe = false, action = "Block", isSkill = true, isProjCast = false, isDashMove = true, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["124643669978920"] = { name = "Lunarian:Flare Step Kick", kind = "Skill", hitFrac = 0.36, fallbackSec = 0.24, range = 22.0, width = 8.0, lunge = 18.0, aoe = false, action = "Block", isSkill = true, isProjCast = false, isDashMove = true, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["133153200058042"] = { name = "Lunarian:Flare Step Dark", kind = "Skill", hitFrac = 0.34, fallbackSec = 0.22, range = 14.0, width = 7.5, lunge = 12.0, aoe = false, action = "Block", isSkill = true, isProjCast = false, isDashMove = true, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["95572424330997"] = { name = "Lunarian:Kindling Shot", kind = "Skill", hitFrac = 0.40, fallbackSec = 0.30, range = 55.0, width = 6.5, lunge = 1.5, projVel = 130, aoe = false, action = "Block", isSkill = true, isProjCast = true, isDashMove = false, isChargeSkill = false, multiHits = 3, multiInterval = 0.14, precision = true },
                    ["83791015420504"] = { name = "Lunarian:Backdraft", kind = "Skill", hitFrac = 0.46, fallbackSec = 0.38, range = 12.5, width = 12.5, lunge = 3.0, aoe = true, action = "Block", isSkill = true, isProjCast = false, isDashMove = false, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["80354277035028"] = { name = "Lunarian:Lamp Out Answer", kind = "Skill", hitFrac = 0.36, fallbackSec = 0.24, range = 12.5, width = 12.5, lunge = 2.0, aoe = true, action = "Block", isSkill = true, isProjCast = false, isDashMove = false, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["139456651841091"] = { name = "Lunarian:Wingfall", kind = "Skill", hitFrac = 0.46, fallbackSec = 0.44, range = 36.0, width = 16.0, lunge = 24.0, aoe = true, action = "Block", isSkill = true, isProjCast = false, isDashMove = true, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["82580808284855"] = { name = "Lunarian:Pyre Grasp Reach", kind = "Skill", hitFrac = 0.36, fallbackSec = 0.28, range = 12.5, width = 8.0, lunge = 4.5, aoe = false, action = "Dodge", isSkill = true, isProjCast = false, isDashMove = true, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["95602191741131"] = { name = "Lunarian:Pyre Grasp Slam", kind = "Skill", hitFrac = 0.46, fallbackSec = 0.38, range = 14.0, width = 14.0, lunge = 8.0, aoe = true, action = "Dodge", isSkill = true, isProjCast = false, isDashMove = true, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["97270859778003"] = { name = "Lunarian:Last Light", kind = "Skill", hitFrac = 0.34, fallbackSec = 0.36, range = 65.0, width = 8.0, lunge = 1.5, projVel = 75, aoe = false, action = "Block", isSkill = true, isProjCast = true, isDashMove = false, isChargeSkill = false, multiHits = 5, multiInterval = 0.167, precision = true },
                    ["112572986841763"] = { name = "Lunarian:Relight", kind = "Skill", hitFrac = 0.48, fallbackSec = 0.30, range = 11.0, width = 11.0, lunge = 1.0, aoe = true, action = "Block", isSkill = true, isProjCast = false, isDashMove = false, isChargeSkill = false, multiHits = 1, multiInterval = 0, precision = true },
                }
                for idStr, info in pairs(tbl) do registerAnim(idStr, info, true) end
            end

            -- Part 4: East Blue Bosses, Grand Line Bosses & 18 Creatures (79 AnimIDs)
            local function registerOverridesPart4()
                local tbl = {
                    ["96929215236849"] = { name = "Axe Hand:Spin", kind = "Skill", hitFrac = 0.24, fallbackSec = 0.35, range = 16.5, lunge = 3.0, aoe = true, action = "Block", isSkill = true, multiHits = 7, multiInterval = 0.25, precision = true },
                    ["78582808605187"] = { name = "Axe Hand:Air Ripple", kind = "Skill", hitFrac = 0.48, fallbackSec = 0.55, range = 27.0, lunge = 4.0, aoe = true, action = "Block", isSkill = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["113059838238937"] = { name = "Axe Hand:Dash Attack", kind = "Skill", hitFrac = 0.36, fallbackSec = 0.40, range = 25.0, width = 9.0, lunge = 12.0, aoe = false, action = "Block", isSkill = true, isDashMove = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["73810513774663"] = { name = "Axe Hand:Three Hit Slash", kind = "Skill", hitFrac = 0.26, fallbackSec = 0.33, range = 15.5, width = 9.0, lunge = 4.5, aoe = false, action = "Block", isSkill = true, isDashMove = true, multiHits = 3, multiInterval = 0.31, precision = true },
                    ["83400515255561"] = { name = "Axe Hand:Downslam", kind = "Skill", hitFrac = 0.47, fallbackSec = 0.52, range = 14.5, lunge = 2.5, aoe = true, action = "Block", isSkill = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["128204717028919"] = { name = "Axe Hand:Ranged Slash", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.46, range = 14.0, width = 8.2, lunge = 2.5, projVel = 110, aoe = false, action = "Block", isSkill = true, isProjCast = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["84001950984256"] = { name = "Misc:GuardLiftThrow", kind = "Skill", hitFrac = 0.36, fallbackSec = 0.34, range = 12.0, width = 7.5, lunge = 4.5, aoe = false, action = "Dodge", isSkill = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["133151734335618"] = { name = "Misc:GuardLiftThrowMirror", kind = "Skill", hitFrac = 0.36, fallbackSec = 0.34, range = 12.0, width = 7.5, lunge = 4.5, aoe = false, action = "Dodge", isSkill = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["78872302452016"] = { name = "Arlong:Kiribachi Frenzy", kind = "Skill", hitFrac = 0.30, fallbackSec = 0.42, range = 17.5, width = 12.0, lunge = 5.5, isDashMove = true, aoe = true, action = "Block", isSkill = true, multiHits = 4, multiInterval = 0.24, precision = true },
                    ["138633370615308"] = { name = "Arlong:Kiribachi Wave", kind = "Skill", hitFrac = 0.48, fallbackSec = 0.56, range = 24.0, width = 18.0, lunge = 3.0, aoe = true, action = "Block", isSkill = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["126018919195330"] = { name = "Arlong:Shark Tooth Drill", kind = "Skill", hitFrac = 0.34, fallbackSec = 0.42, range = 32.0, width = 9.5, lunge = 18.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["125961110491369"] = { name = "Arlong:Shoryo no Mizu", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.46, range = 28.0, width = 10.5, lunge = 3.0, projVel = 120, aoe = false, action = "Block", isSkill = true, isProjCast = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["133946383918156"] = { name = "Arlong:Tooth Gum", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.48, range = 18.0, width = 9.5, lunge = 8.0, isDashMove = true, aoe = false, action = "Dodge", isSkill = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["80185500126912"] = { name = "Misc:ArlongWaterStrike", kind = "Skill", hitFrac = 0.36, fallbackSec = 0.38, range = 24.0, width = 10.0, lunge = 14.0, isDashMove = true, aoe = true, action = "Block", isSkill = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["108327939770296"] = { name = "Misc:ArlongReturnLeap", kind = "Skill", hitFrac = 0.58, fallbackSec = 0.65, range = 18.0, width = 12.0, lunge = 12.0, isDashMove = true, aoe = true, action = "Block", isSkill = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["88479910028307"] = { name = "Bandit King:Highway Robbery", kind = "Skill", hitFrac = 0.36, fallbackSec = 0.40, range = 28.0, width = 9.0, lunge = 24.9, isDashMove = true, aoe = false, action = "Dodge", isSkill = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["125931521684622"] = { name = "Bandit King:Triple Crescent", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.44, range = 16.0, width = 12.0, lunge = 3.0, projVel = 110, aoe = false, action = "Block", isSkill = true, isProjCast = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["131731665714584"] = { name = "Bandit King:Vulture Drop", kind = "Skill", hitFrac = 0.56, fallbackSec = 0.68, range = 22.0, width = 14.0, lunge = 14.0, isDashMove = true, aoe = true, action = "Block", isSkill = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["137626802248311"] = { name = "Bandit King:Zigzag Raid", kind = "Skill", hitFrac = 0.34, fallbackSec = 0.42, range = 28.0, width = 9.0, lunge = 16.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, multiHits = 3, multiInterval = 0.30, precision = true },
                    ["95007761568414"] = { name = "Bandit King:Zigzag Raid Dash", kind = "Skill", hitFrac = 0.32, fallbackSec = 0.28, range = 26.0, width = 8.5, lunge = 18.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["82889919471478"] = { name = "Crocodile:Barchan", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.65, range = 19.0, width = 12.0, lunge = 5.0, aoe = false, action = "Block", isSkill = true, isDashMove = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["70892891104480"] = { name = "Crocodile:Desert Encierro", kind = "Skill", hitFrac = 0.32, fallbackSec = 0.67, range = 16.0, width = 9.0, lunge = 6.0, aoe = false, action = "Dodge", isSkill = true, isDashMove = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["128782669708101"] = { name = "Crocodile:Desert Girasole", kind = "Skill", hitFrac = 0.72, fallbackSec = 1.35, range = 28.0, width = 28.0, lunge = 2.0, aoe = true, action = "Dodge", isSkill = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["111107628413019"] = { name = "Crocodile:Desert Spada", kind = "Skill", hitFrac = 0.64, fallbackSec = 0.82, range = 20.0, width = 11.0, lunge = 3.0, projVel = 110, aoe = false, action = "Block", isSkill = true, isProjCast = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["114576910402673"] = { name = "Crocodile:Ground Death", kind = "Skill", hitFrac = 0.48, fallbackSec = 0.68, range = 34.0, width = 34.0, lunge = 2.0, aoe = true, action = "Dodge", isSkill = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["98789583066079"] = { name = "Crocodile:Sables", kind = "Skill", hitFrac = 0.68, fallbackSec = 1.58, range = 22.0, width = 17.0, lunge = 2.0, projVel = 75, aoe = true, action = "Block", isSkill = true, isProjCast = true, isDashMove = false, multiHits = 2, multiInterval = 0.40, precision = true },
                    ["109187880818933"] = { name = "Crocodile:Sables Pesado", kind = "Skill", hitFrac = 0.78, fallbackSec = 0.97, range = 28.0, width = 18.0, lunge = 2.0, aoe = true, action = "Dodge", isSkill = true, isProjCast = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["100501768387031"] = { name = "Hihimaru:Left Slash / Bounding Thrust", kind = "Skill", hitFrac = 0.40, fallbackSec = 0.38, range = 18.0, width = 14.0, lunge = 14.0, aoe = false, action = "Block", isSkill = true, isDashMove = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["70807136935565"] = { name = "Hihimaru:Right Slash", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.40, range = 16.0, width = 14.0, lunge = 3.84, aoe = false, action = "Block", isSkill = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["105390861223052"] = { name = "Hihimaru:X Slash", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.44, range = 18.0, width = 16.0, lunge = 7.2, aoe = false, action = "Block", isSkill = true, isDashMove = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["102412587140935"] = { name = "Hihimaru:Skyfall Cleave", kind = "Skill", hitFrac = 0.48, fallbackSec = 0.50, range = 16.0, width = 16.0, lunge = 4.0, aoe = true, action = "Block", isSkill = true, isDashMove = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["100050811671224"] = { name = "Beast:Bite / BeakLunge / Attack1,3", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.36, range = 12.0, width = 8.0, lunge = 4.0, aoe = false, action = "Block", isSkill = true, isDashMove = false, requireSkillState = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["102970303989321"] = { name = "Beast:ClawStrike / ArmamentClaw / Attack2,4", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.38, range = 12.5, width = 8.5, lunge = 3.5, aoe = false, action = "Block", isSkill = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["81263191190957"] = { name = "Beast:Leap / Pounce", kind = "Skill", hitFrac = 0.40, fallbackSec = 0.40, range = 18.0, width = 9.0, lunge = 10.0, aoe = true, action = "Block", isSkill = true, isDashMove = true, requireSkillState = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["107651366163903"] = { name = "BigRedBird:AirRake", kind = "Skill", hitFrac = 0.40, fallbackSec = 0.38, range = 16.0, width = 9.0, lunge = 8.0, aoe = false, action = "Block", isSkill = true, isDashMove = true, requireSkillState = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["90416629153010"] = { name = "BigRedBird:BlazingTakeoff", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.46, range = 18.0, width = 18.0, lunge = 3.0, aoe = true, action = "Block", isSkill = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["138476046365118"] = { name = "BigRedBird:FeatherVolley", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.42, range = 14.0, width = 8.0, lunge = 2.0, projVel = 60, aoe = false, action = "Block", isSkill = true, isProjCast = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["138290467811647"] = { name = "BigRedBird:FlameGust", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.42, range = 15.0, width = 9.0, lunge = 2.0, projVel = 90, aoe = false, action = "Block", isSkill = true, isProjCast = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["99177367996865"] = { name = "BigRedBird:Peck", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.36, range = 12.5, width = 7.5, lunge = 3.5, aoe = false, action = "Block", isSkill = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["106058643411131"] = { name = "BigRedBird:Pin / Griffin:Fling", kind = "Skill", hitFrac = 0.38, fallbackSec = 0.38, range = 15.0, width = 8.5, lunge = 6.0, aoe = false, action = "Dodge", isSkill = true, isDashMove = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["74513017962373"] = { name = "BigRedBird:TalonDive / Griffin:Swoop", kind = "Skill", hitFrac = 0.38, fallbackSec = 0.40, range = 24.0, width = 9.0, lunge = 14.0, aoe = false, action = "Block", isSkill = true, isDashMove = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["81742579176027"] = { name = "BigRedBird:WingBuffet / Griffin:WingBuffet", kind = "Skill", hitFrac = 0.46, fallbackSec = 0.46, range = 19.0, width = 19.0, lunge = 2.0, aoe = true, action = "Block", isSkill = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["84267450017561"] = { name = "Bird:Bird Spin", kind = "Skill", hitFrac = 0.24, fallbackSec = 0.28, range = 14.0, width = 12.0, lunge = 5.0, aoe = true, action = "Block", isSkill = true, isDashMove = true, multiHits = 3, multiInterval = 0.24, precision = true },
                    ["114153380206573"] = { name = "Bird:Talon Attack", kind = "Skill", hitFrac = 0.38, fallbackSec = 0.38, range = 20.0, width = 8.5, lunge = 11.0, aoe = false, action = "Block", isSkill = true, isDashMove = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["72390052235800"] = { name = "Bird:Wind Gust", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.40, range = 14.0, width = 8.5, lunge = 2.0, projVel = 90, aoe = false, action = "Block", isSkill = true, isProjCast = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["109682839269031"] = { name = "Bear:BellyFlop", kind = "Skill", hitFrac = 0.48, fallbackSec = 0.52, range = 18.0, width = 18.0, lunge = 4.0, aoe = true, action = "Block", isSkill = true, isDashMove = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["117318225740137"] = { name = "Bear:Bite", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.38, range = 12.0, width = 8.0, lunge = 3.0, aoe = false, action = "Block", isSkill = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["139820509575442"] = { name = "Bear:ClawSwipe", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.40, range = 13.0, width = 9.0, lunge = 3.5, aoe = false, action = "Block", isSkill = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["77929604663437"] = { name = "Bear:ClawSwipeMirror", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.40, range = 13.0, width = 9.0, lunge = 3.5, aoe = false, action = "Block", isSkill = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["107019325765831"] = { name = "Bear:GrabBite", kind = "Skill", hitFrac = 0.38, fallbackSec = 0.38, range = 13.5, width = 8.5, lunge = 4.5, aoe = false, action = "Dodge", isSkill = true, isDashMove = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["110699461764170"] = { name = "Bear:GrabThrow", kind = "Skill", hitFrac = 0.46, fallbackSec = 0.45, range = 14.0, width = 9.0, lunge = 2.0, aoe = false, action = "Dodge", isSkill = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["130407598662854"] = { name = "BlueSnake:CoilSpin", kind = "Skill", hitFrac = 0.36, fallbackSec = 0.38, range = 14.0, width = 14.0, lunge = 2.0, aoe = true, action = "Block", isSkill = true, isDashMove = false, multiHits = 2, multiInterval = 0.22, precision = true },
                    ["137984296185844"] = { name = "BlueSnake:ConstrictCatch", kind = "Skill", hitFrac = 0.36, fallbackSec = 0.38, range = 15.0, width = 8.5, lunge = 6.0, aoe = false, action = "Dodge", isSkill = true, isDashMove = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["81261679852201"] = { name = "BlueSnake:FangRush", kind = "Skill", hitFrac = 0.36, fallbackSec = 0.38, range = 22.0, width = 8.5, lunge = 11.0, aoe = false, action = "Block", isSkill = true, isDashMove = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["75890410292101"] = { name = "BlueSnake:LatchOn", kind = "Skill", hitFrac = 0.36, fallbackSec = 0.38, range = 16.0, width = 8.0, lunge = 7.0, aoe = false, action = "Dodge", isSkill = true, isDashMove = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["131022780902140"] = { name = "BlueSnake:LungeBite", kind = "Skill", hitFrac = 0.38, fallbackSec = 0.38, range = 18.0, width = 8.0, lunge = 8.0, aoe = false, action = "Block", isSkill = true, isDashMove = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["83621641402668"] = { name = "BlueSnake:TailCatch", kind = "Skill", hitFrac = 0.38, fallbackSec = 0.40, range = 16.0, width = 9.0, lunge = 4.0, aoe = false, action = "Dodge", isSkill = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["103737891786835"] = { name = "BlueSnake:TailThrow", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.44, range = 16.0, width = 9.0, lunge = 2.0, aoe = false, action = "Dodge", isSkill = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["77809829991384"] = { name = "BlueSnake:VenomSpit", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.42, range = 13.0, width = 7.5, lunge = 2.0, projVel = 60, aoe = false, action = "Block", isSkill = true, isProjCast = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["128796598302685"] = { name = "Centipede:BodySlam", kind = "Skill", hitFrac = 0.46, fallbackSec = 0.48, range = 19.0, width = 19.0, lunge = 3.0, aoe = true, action = "Block", isSkill = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["104885447215622"] = { name = "Centipede:CoilLash", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.40, range = 16.0, width = 10.0, lunge = 4.0, aoe = false, action = "Block", isSkill = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["122008208889964"] = { name = "Centipede:FangBite", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.38, range = 13.0, width = 8.0, lunge = 3.5, aoe = false, action = "Block", isSkill = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["135459357189200"] = { name = "Centipede:RearStrike", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.42, range = 15.0, width = 9.0, lunge = 3.0, aoe = true, action = "Block", isSkill = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["139989163298025"] = { name = "Centipede:VenomSpit", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.42, range = 13.0, width = 7.5, lunge = 2.0, projVel = 60, aoe = false, action = "Block", isSkill = true, isProjCast = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["70751366868961"] = { name = "Monkey:Ground Slam", kind = "Skill", hitFrac = 0.46, fallbackSec = 0.48, range = 19.0, width = 19.0, lunge = 3.0, aoe = true, action = "Block", isSkill = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["83281294196458"] = { name = "Monkey:Punch", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.38, range = 14.0, width = 9.0, lunge = 3.5, aoe = false, action = "Block", isSkill = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["125993552977935"] = { name = "PurpleLizard:JawBite", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.44, range = 22.0, width = 11.0, lunge = 4.0, aoe = false, action = "Block", isSkill = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["106409317725162"] = { name = "PurpleLizard:PoisonSpit", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.44, range = 18.0, width = 9.0, lunge = 2.0, projVel = 60, aoe = false, action = "Block", isSkill = true, isProjCast = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["104633021689518"] = { name = "PurpleLizard:ScrambleCharge", kind = "Skill", hitFrac = 0.34, fallbackSec = 0.42, range = 28.0, width = 14.0, lunge = 16.5, aoe = false, action = "Block", isSkill = true, isDashMove = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["81045399002200"] = { name = "PurpleLizard:TailSlam", kind = "Skill", hitFrac = 0.48, fallbackSec = 0.54, range = 28.0, width = 28.0, lunge = 2.0, aoe = true, action = "Block", isSkill = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["74659165637922"] = { name = "PurpleLizard:TailSlamTriple", kind = "Skill", hitFrac = 0.26, fallbackSec = 0.42, range = 28.0, width = 28.0, lunge = 2.0, aoe = true, action = "Block", isSkill = true, isDashMove = false, multiHits = 3, multiInterval = 0.38, precision = true },
                    ["124927470980471"] = { name = "PurpleLizard:TailSweep", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.46, range = 36.0, width = 36.0, lunge = 2.0, aoe = true, action = "Block", isSkill = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["114518946165429"] = { name = "PurpleLizard:ThrashCatch", kind = "Skill", hitFrac = 0.38, fallbackSec = 0.40, range = 22.0, width = 12.0, lunge = 5.0, aoe = false, action = "Dodge", isSkill = true, isDashMove = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["93831786293045"] = { name = "PurpleLizard:Thrash", kind = "Skill", hitFrac = 0.40, fallbackSec = 0.42, range = 20.0, width = 14.0, lunge = 3.0, aoe = true, action = "Dodge", isSkill = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["75683910268979"] = { name = "SandCroc:BellySlide", kind = "Skill", hitFrac = 0.36, fallbackSec = 0.40, range = 22.0, width = 12.0, lunge = 12.0, aoe = false, action = "Block", isSkill = true, isDashMove = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["127067400781602"] = { name = "SandCroc:Bite", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.38, range = 13.5, width = 8.5, lunge = 3.5, aoe = false, action = "Block", isSkill = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["100393207364350"] = { name = "SandCroc:DeathRollCatch", kind = "Skill", hitFrac = 0.36, fallbackSec = 0.38, range = 16.0, width = 9.0, lunge = 6.0, aoe = false, action = "Dodge", isSkill = true, isDashMove = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["114679940525222"] = { name = "SandCroc:SandAmbush", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.46, range = 18.0, width = 18.0, lunge = 4.0, aoe = true, action = "Block", isSkill = true, isDashMove = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["129966519760742"] = { name = "SandCroc:TailClub", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.42, range = 16.0, width = 12.0, lunge = 3.0, aoe = true, action = "Block", isSkill = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    -- Sonnar (Skypiea Cloud God Boss — PlaceVersion 1310 update) (8)
                    ["93714326124901"]  = { name = "Sonnar:Bell Toll", kind = "Skill", hitFrac = 0.46, fallbackSec = 0.50, range = 36.0, width = 36.0, lunge = 0.0, aoe = true, action = "Block", isSkill = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["103885409753707"] = { name = "Sonnar:Chain Arc", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.46, range = 52.0, width = 12.0, lunge = 0.0, projVel = 120, aoe = false, action = "Block", isSkill = true, isProjCast = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["84390789057920"]  = { name = "Sonnar:Final Toll", kind = "Skill", hitFrac = 0.58, fallbackSec = 0.72, range = 44.0, width = 44.0, lunge = 0.0, aoe = true, action = "Dodge", isSkill = true, isHeavy = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["132791734092051"] = { name = "Sonnar:Flash Step", kind = "Skill", hitFrac = 0.52, fallbackSec = 0.36, range = 40.0, width = 9.0, lunge = 28.0, aoe = false, action = "Block", isSkill = true, isDashMove = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["101947613079970"] = { name = "Sonnar:Fork Strike", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.38, range = 18.0, width = 10.0, lunge = 6.0, aoe = false, action = "Block", isSkill = true, isDashMove = false, multiHits = 2, multiInterval = 0.24, precision = true },
                    ["122140857736657"] = { name = "Sonnar:Six Bells Judgment", kind = "Skill", hitFrac = 0.52, fallbackSec = 0.65, range = 68.0, width = 22.0, lunge = 0.0, aoe = true, action = "Dodge", isSkill = true, isDashMove = false, multiHits = 3, multiInterval = 0.32, precision = true },
                    ["109939789743799"] = { name = "Sonnar:Sky Lance", kind = "Skill", hitFrac = 0.46, fallbackSec = 0.48, range = 62.0, width = 12.0, lunge = 0.0, projVel = 135, aoe = true, action = "Block", isSkill = true, isProjCast = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                    ["113339011882346"] = { name = "Sonnar:Thunder Serpent", kind = "Skill", hitFrac = 0.56, fallbackSec = 0.68, range = 68.0, width = 16.0, lunge = 0.0, projVel = 105, aoe = true, action = "Dodge", isSkill = true, isProjCast = true, isChargeSkill = true, isDashMove = false, multiHits = 1, multiInterval = 0, precision = true },
                }
                for idStr, info in pairs(tbl) do registerAnim(idStr, info, true) end
            end
            registerOverridesPart1()
            registerOverridesPart2()
            registerOverridesPart3()
            registerOverridesPart4()
        end
        buildAnimCatalog()
        loadSavedCalibrations()

        -- ====================================================================
        -- 2. EXACT GEOMETRY ENGINE (GroundTelegraph + Path + Accurate Front Melee Box)
        -- ====================================================================
        local FACE_BIND_NAME = "BeverlyParryFaceLock"
        PE.faceLockTarget = nil
        PE.faceLockUntil = 0
        PE.faceLockActive = false

        local function releaseFaceLock()
            PE.faceLockTarget = nil
            PE.faceLockUntil = 0
            if PE.faceLockActive then
                PE.faceLockActive = false
                local h = getHum()
                if h then pcall(function() h.AutoRotate = true end) end
            end
        end
        PE.releaseFaceLock = releaseFaceLock

        function PE.unbindFaceLock()
            releaseFaceLock()
            pcall(function() RunService:UnbindFromRenderStep(FACE_BIND_NAME) end)
        end

        pcall(function() RunService:UnbindFromRenderStep(FACE_BIND_NAME) end)
        RunService:BindToRenderStep(FACE_BIND_NAME, Enum.RenderPriority.Character.Value + 5, function()
            if not S.live or S.unloading or E.FourBluesLoadEpoch ~= loadEpoch then
                PE.unbindFaceLock()
                return
            end
            if not PE.faceLockTarget or os.clock() >= (PE.faceLockUntil or 0) or not S.parry.autoFace or not S.parry.autoParry then
                if PE.faceLockActive then releaseFaceLock() end
                return
            end
            local char = getChar()
            local hrp = getHRP(char)
            local hum = getHum(char)
            if not hrp or not hum or hum.Health <= 0 then
                releaseFaceLock()
                return
            end
            local st = char:GetAttribute("ServerState")
            if st == "KnockedDown" or st == "Unconscious" or st == "Carried" or st == "Dying" then
                releaseFaceLock()
                return
            end
            local tPos = nil
            if typeof(PE.faceLockTarget) == "Vector3" then
                tPos = PE.faceLockTarget
            elseif typeof(PE.faceLockTarget) == "Instance" and PE.faceLockTarget.Parent then
                tPos = getModelPosition(PE.faceLockTarget)
            end
            if not tPos then
                releaseFaceLock()
                return
            end
            local flat = Vector3.new(tPos.X, hrp.Position.Y, tPos.Z)
            if (flat - hrp.Position).Magnitude > 0.4 then
                if not PE.faceLockActive then
                    PE.faceLockActive = true
                    pcall(function() hum.AutoRotate = false end)
                end
                hrp.CFrame = CFrame.lookAt(hrp.Position, flat)
            end
        end)

        local function facePosition(targetPos, lockDur)
            if not S.parry.autoFace or not targetPos then return end
            local hrp = getHRP()
            if hrp then
                local flat = Vector3.new(targetPos.X, hrp.Position.Y, targetPos.Z)
                if (flat - hrp.Position).Magnitude > 0.4 then
                    hrp.CFrame = CFrame.lookAt(hrp.Position, flat)
                end
            end
            PE.faceLockTarget = targetPos
            PE.faceLockUntil = math.max(PE.faceLockUntil or 0, os.clock() + (lockDur or 0.16))
        end

        local function faceAttacker(attacker, lockDur)
            if not S.parry.autoFace or not attacker then return end
            local aPos = getModelPosition(attacker)
            if aPos then
                local hrp = getHRP()
                if hrp then
                    local flat = Vector3.new(aPos.X, hrp.Position.Y, aPos.Z)
                    if (flat - hrp.Position).Magnitude > 0.4 then
                        hrp.CFrame = CFrame.lookAt(hrp.Position, flat)
                    end
                end
            end
            PE.faceLockTarget = attacker
            PE.faceLockUntil = math.max(PE.faceLockUntil or 0, os.clock() + (lockDur or 0.16))
        end

        local function isAttackerAliveAndActive(attacker)
            if not attacker then return true end
            if not attacker.Parent then return false end
            local aHum = attacker:FindFirstChildOfClass("Humanoid")
            if aHum and aHum.Health <= 0 then return false end
            local aSt = attacker:GetAttribute("ServerState")
            if aSt == "Stunned" or aSt == "PostureBroken" or aSt == "KnockedDown" or aSt == "Unconscious" or aSt == "Dying" or aSt == "Deflected" then
                return false
            end
            return true
        end

        local function getAttackerScale(attacker)
            if not attacker or not attacker:IsA("Model") then return 1 end
            local ok, sc = pcall(attacker.GetScale, attacker)
            if ok and type(sc) == "number" and sc > 0.1 then
                return math.clamp(sc, 0.9, 2.4)
            end
            return 1
        end

        local function isCombatTelegraphKind(kind)
            if kind == nil then return true end
            local k = string.lower(tostring(kind))
            if k == "" or k == "parryable" or k == "white"
                or k == "unblockable" or k == "guardbreak" or k == "orange"
                or k == "unparryable" or k == "grab" or k == "crimson" or k == "blue" or k == "red" then
                return true
            end
            return false
        end

        local function parseGroundPath(attacker)
            local raw = attacker and attacker:GetAttribute("GroundTelegraphPath")
            if type(raw) ~= "string" or raw == "" then return nil end
            local lanes = {}
            for _, seg in ipairs(string.split(raw, ";")) do
                local parts = string.split(seg, "|")
                local ox, oy, oz = tonumber(parts[2]), tonumber(parts[3]), tonumber(parts[4])
                local dx, dz = tonumber(parts[5]), tonumber(parts[6])
                local rng, wid = tonumber(parts[7]), tonumber(parts[8])
                local off, hitAt = tonumber(parts[9]), tonumber(parts[10])
                if ox and oy and oz and dx and dz and rng and rng > 0 and wid and off and hitAt then
                    local dirFlat = Vector3.new(dx, 0, dz)
                    if dirFlat.Magnitude > 0.05 then
                        local fwd = dirFlat.Unit
                        table.insert(lanes, {
                            key = parts[1] or "",
                            originPos = Vector3.new(ox, oy, oz),
                            fwd = fwd,
                            right = Vector3.new(-fwd.Z, 0, fwd.X),
                            range = rng,
                            width = (wid > 0) and wid or rng,
                            offset = off,
                            hitAtServer = hitAt,
                        })
                    end
                end
            end
            return (#lanes > 0) and lanes or nil
        end
        PE.parseGroundPath = parseGroundPath

        local function hasFreshGroundTelegraph(model)
            if not model then return false end
            local tKind = model:GetAttribute("TelegraphKind")
            if tKind ~= nil and not isCombatTelegraphKind(tKind) then return false end
            local srvNow = Workspace:GetServerTimeNow()
            local lanes = parseGroundPath(model)
            if lanes then
                for _, lane in ipairs(lanes) do
                    if lane.hitAtServer >= (srvNow - 0.16) then return true end
                end
            end
            local shape = model:GetAttribute("GroundTelegraphShape")
            local activeUntil = model:GetAttribute("TelegraphActiveUntil")
            return (type(shape) == "string" and shape ~= "")
                and (type(activeUntil) ~= "number" or activeUntil >= (srvNow - 0.18))
        end

        local function evalGroundLane(lane, myPos)
            if not lane or not myPos then return false, nil, 0 end
            local center = lane.originPos + lane.fwd * (lane.range * 0.5 + lane.offset)
            local rel = myPos - center
            if math.abs(rel.Y) > 16 then return false, nil, 0 end
            local relFlat = Vector3.new(rel.X, 0, rel.Z)
            local fwdDist = relFlat:Dot(lane.fwd)
            local sideDist = relFlat:Dot(lane.right)
            local pad = 2.6
            local halfL = (lane.range * 0.5) + pad
            local halfW = (lane.width * 0.5) + pad
            local inLane = (math.abs(fwdDist) <= halfL) and (math.abs(sideDist) <= halfW)
            local sideSign = (sideDist >= 0) and 1 or -1
            local evadeDir = (lane.right * sideSign + (-lane.fwd * 0.2)).Unit
            local exitDist = math.clamp((halfW - math.abs(sideDist)) + 4.0, 5, 16)
            return inLane, evadeDir, exitDist
        end

        local function getRelCoords(attacker)
            local hrp = getHRP()
            local aHrp = attacker and attacker:IsA("Model") and attacker:FindFirstChild("HumanoidRootPart") or nil
            if not hrp or not aHrp then return nil, nil, nil end
            local d = hrp.Position - aHrp.Position
            local flat = Vector3.new(d.X, 0, d.Z)
            local look = Vector3.new(aHrp.CFrame.LookVector.X, 0, aHrp.CFrame.LookVector.Z)
            if look.Magnitude < 0.01 then look = Vector3.new(0, 0, -1) else look = look.Unit end
            local right = Vector3.new(-look.Z, 0, look.X)
            return d.Magnitude, flat:Dot(look), flat:Dot(right)
        end

        local function evalAttackHitbox(attacker, customRange, isAoe, requireFacing, customWidth, remSec, lungeBonus, isDashMove)
            if not attacker then return true, nil, "Global", 0, 0 end
            if attacker == getChar() then return false, nil, "Self", 999, 0 end
            local hrp = getHRP()
            local aHrp = attacker:IsA("Model") and attacker:FindFirstChild("HumanoidRootPart") or nil
            local aPos = aHrp and aHrp.Position or getModelPosition(attacker)
            if not hrp or not aPos then return false, nil, "NoPos", 999, 0 end

            local rawDelta = hrp.Position - aPos
            local rawDist = rawDelta.Magnitude
            local dy = math.abs(rawDelta.Y)
            local flatRaw = Vector3.new(rawDelta.X, 0, rawDelta.Z)
            local awayFlat = (flatRaw.Magnitude > 0.05) and flatRaw.Unit or Vector3.new(0, 0, 1)

            -- 1. Exact GroundTelegraphPath lanes
            local srvNow = Workspace:GetServerTimeNow()
            if S.parry.hitboxCheck then
                local lanes = parseGroundPath(attacker)
                if lanes then
                    for _, lane in ipairs(lanes) do
                        if lane.hitAtServer >= (srvNow - 0.16) then
                            local inL, evDir, exDist = evalGroundLane(lane, hrp.Position)
                            if inL then
                                PE.lastHitboxInfo = string.format("Path(%.0fx%.0f) IN", lane.range, lane.width)
                                return true, evDir, "Path", rawDist, exDist
                            end
                        end
                    end
                end
            end

            -- 2. Exact GroundTelegraphShape (100% matching GroundTelegraph.refreshShapePose!)
            local shape = S.parry.hitboxCheck and attacker:GetAttribute("GroundTelegraphShape") or nil
            local activeUntil = attacker:GetAttribute("TelegraphActiveUntil")
            local gtKind = attacker:GetAttribute("TelegraphKind")
            local gtFresh = (type(shape) == "string" and shape ~= "")
                and (gtKind == nil or isCombatTelegraphKind(gtKind))
                and (type(activeUntil) ~= "number" or activeUntil >= (srvNow - 0.18))

            if gtFresh then
                local lowShape = string.lower(shape)
                local originAttr = attacker:GetAttribute("GroundTelegraphOrigin")
                local originPos = (typeof(originAttr) == "CFrame") and originAttr.Position or aPos
                local baseLook = (typeof(originAttr) == "CFrame") and originAttr.LookVector
                    or (aHrp and aHrp.CFrame.LookVector or Vector3.new(0, 0, -1))
                local fwd = Vector3.new(baseLook.X, 0, baseLook.Z)
                if fwd.Magnitude < 0.01 then fwd = Vector3.new(0, 0, -1) else fwd = fwd.Unit end

                local bearing = tonumber(attacker:GetAttribute("GroundTelegraphBearing")) or 0
                if (lowShape == "cone" or typeof(originAttr) ~= "CFrame") and math.abs(bearing) > 0.01 then
                    fwd = (CFrame.fromAxisAngle(Vector3.yAxis, -math.rad(bearing)):VectorToWorldSpace(fwd))
                    fwd = Vector3.new(fwd.X, 0, fwd.Z).Unit
                end

                local right = Vector3.new(-fwd.Z, 0, fwd.X)
                local offsetAttr = attacker:GetAttribute("GroundTelegraphOffset")
                local scalarOff = 0
                if type(offsetAttr) == "number" then
                    scalarOff = offsetAttr
                elseif typeof(offsetAttr) == "Vector3" and offsetAttr.Magnitude > 0.01 then
                    originPos = CFrame.lookAt(originPos, originPos + fwd):PointToWorldSpace(offsetAttr)
                end

                local anchor = string.lower(tostring(attacker:GetAttribute("GroundTelegraphOriginAnchor") or "forward"))
                local gtRange = tonumber(attacker:GetAttribute("GroundTelegraphRange")) or customRange or S.parry.range or 22
                local gtWidth = tonumber(attacker:GetAttribute("GroundTelegraphWidth")) or 10
                local gtArc = tonumber(attacker:GetAttribute("GroundTelegraphArcDegrees")) or 90
                local pad = 2.6

                local trackTarget = attacker:GetAttribute("GroundTelegraphTrackTarget")
                local trackMode = attacker:GetAttribute("GroundTelegraphTrackMode")
                local lockedAt = tonumber(attacker:GetAttribute("GroundTelegraphLockedAt")) or 0
                local trackingUs = ((trackTarget == LocalPlayer.Name) or (trackTarget == nil and trackMode == "At" and rawDist <= (gtRange + 6)))
                    and (lockedAt <= 0 or srvNow < lockedAt)

                local gtDy = math.abs(hrp.Position.Y - originPos.Y)
                if gtDy > 16 and not trackingUs then
                    return false, awayFlat, shape .. ":HighY", rawDist, 0
                end

                if lowShape == "box" or lowShape == "rectangle" or lowShape == "line" then
                    local center = (anchor ~= "mob" and anchor ~= "center")
                        and (originPos + fwd * (gtRange * 0.5 + scalarOff))
                        or originPos
                    local relFlat = Vector3.new(hrp.Position.X - center.X, 0, hrp.Position.Z - center.Z)
                    local fwdDist = relFlat:Dot(fwd)
                    local sideDist = relFlat:Dot(right)
                    local halfL = (gtRange * 0.5) + pad
                    local halfW = (gtWidth * 0.5) + pad
                    local inBox = trackingUs or ((math.abs(fwdDist) <= halfL) and (math.abs(sideDist) <= halfW))
                    local sideSign = (sideDist >= 0) and 1 or -1
                    local evadeDir = (right * sideSign + (-fwd * 0.2)).Unit
                    local exitDist = math.clamp((halfW - math.abs(sideDist)) + 4.5, 5, 17)
                    PE.lastHitboxInfo = string.format("Box(%.0fx%.0f)%s", gtRange, gtWidth, inBox and " IN" or " OUT")
                    return inBox, evadeDir, "Box", rawDist, exitDist

                elseif lowShape == "cone" or lowShape == "wedge" or lowShape == "arc" then
                    local apex = originPos + fwd * scalarOff
                    local relFlat = Vector3.new(hrp.Position.X - apex.X, 0, hrp.Position.Z - apex.Z)
                    local d = relFlat.Magnitude
                    local r = gtRange + pad
                    local halfRad = math.rad(math.clamp(gtArc * 0.5 + 8, 12, 175))
                    local dot = (d > 0.05) and (relFlat.Unit:Dot(fwd)) or 1
                    local sideDist = relFlat:Dot(right)
                    local inCone = trackingUs or ((d <= r) and (d <= 4.0 or dot >= math.cos(halfRad)))
                    local sideSign = (sideDist >= 0) and 1 or -1
                    local evadeDir = (right * sideSign + (-fwd * 0.35)).Unit
                    local exitDist = math.clamp((r - d) * 0.6 + 6.5, 6, 17)
                    PE.lastHitboxInfo = string.format("Cone(%.0f/%d)%s", gtRange, math.floor(gtArc), inCone and " IN" or " OUT")
                    return inCone, evadeDir, "Cone", rawDist, exitDist

                else -- Circle
                    local center = originPos + fwd * scalarOff
                    local cFlat = Vector3.new(hrp.Position.X - center.X, 0, hrp.Position.Z - center.Z)
                    local d = cFlat.Magnitude
                    local r = gtRange + pad
                    local inCircle = trackingUs or (d <= r)
                    local evadeDir = (d > 0.05) and cFlat.Unit or (-fwd)
                    local exitDist = math.clamp((r - d) + 4.5, 6, 19)
                    PE.lastHitboxInfo = string.format("Circle(r%.0f)%s", gtRange, inCircle and " IN" or " OUT")
                    return inCircle, evadeDir, "Circle", d, exitDist
                end
            end

            -- 3. Unified Accurate Melee / Skill Geometry (No over-inflated lunge on stationary M1!)
            local scale = getAttackerScale(attacker)
            local dtPred = (S.parry.predictVelocity and type(remSec) == "number") and math.clamp(remSec, 0, 0.25) or 0
            local predPos = aPos
            local movingToward = false
            if dtPred > 0.01 and aHrp then
                local vel = aHrp.AssemblyLinearVelocity
                local hVel = Vector3.new(vel.X, 0, vel.Z)
                if hVel.Magnitude > 2.5 and hVel.Magnitude < 220 then
                    predPos = aPos + hVel * dtPred
                    if flatRaw.Magnitude > 0.5 and hVel:Dot(flatRaw.Unit) > 2.5 then
                        movingToward = true
                    end
                end
            end
            -- Only add lunge reach when dash/lunge/crit move OR attacker is actually moving toward us!
            local lungeAdd = 0
            if S.parry.predictVelocity and dtPred > 0.01 then
                if isDashMove then
                    lungeAdd = tonumber(lungeBonus) or 4.5
                elseif movingToward then
                    lungeAdd = math.min(tonumber(lungeBonus) or 1.6, 2.4)
                end
            end

            if isAoe then
                local effR = (customRange or S.parry.range or 18) * math.max(1, scale * 0.85) + 1.8 + (lungeAdd * 0.5)
                local dCur = flatRaw.Magnitude
                local dPred = Vector3.new(hrp.Position.X - predPos.X, 0, hrp.Position.Z - predPos.Z).Magnitude
                local bestD = math.min(dCur, dPred)
                local inAoe = (bestD <= effR) and (dy <= 14)
                local exitDist = math.clamp((effR - bestD) + 4.5, 6, 17)
                return inAoe, awayFlat, "AoE", bestD, exitDist
            end

            local reach = (customRange or 9.2) * math.max(1, scale * 0.88) + lungeAdd
            local backOverlap = (customWidth and customWidth <= 4.5) and 1.0 or (1.8 * scale)
            local sidePad = (customWidth and customWidth <= 4.5) and 1.4 or 2.8
            local boxW = ((customWidth or 6.6) * math.max(1, scale * 0.88)) + sidePad
            local halfW = boxW * 0.5

            if dy > (10 * scale) then
                return false, awayFlat, "HighY", rawDist, 0
            end

            if S.parry.hitboxCheck and requireFacing and aHrp then
                local aLook = Vector3.new(aHrp.CFrame.LookVector.X, 0, aHrp.CFrame.LookVector.Z)
                local fwd = (aLook.Magnitude > 0.05) and aLook.Unit or Vector3.new(0, 0, -1)
                local right = Vector3.new(-fwd.Z, 0, fwd.X)

                local function testBoxAt(basePos)
                    local rf = Vector3.new(hrp.Position.X - basePos.X, 0, hrp.Position.Z - basePos.Z)
                    local fd = rf:Dot(fwd)
                    local sd = rf:Dot(right)
                    return (fd >= -backOverlap) and (fd <= reach) and (math.abs(sd) <= halfW), fd, sd
                end

                local inCur, fd1, sd1 = testBoxAt(aPos)
                local inPred = false
                if not inCur and predPos ~= aPos then
                    inPred = testBoxAt(predPos)
                end
                local inBox = inCur or inPred
                local sideSign = (sd1 >= 0) and 1 or -1
                local evadeDir = (right * sideSign + (-fwd * 0.25)).Unit
                local exitDist = math.clamp((halfW - math.abs(sd1)) + 4.0, 5, 13)
                return inBox, evadeDir, inBox and "MeleeBox" or (fd1 < -backOverlap and "Behind" or "OutBox"), rawDist, exitDist
            end

            if rawDist > (reach + 1.2) then
                return false, awayFlat, "OutRange", rawDist, 0
            end
            return true, awayFlat, "Melee", rawDist, math.clamp((reach - rawDist) + 4.0, 6, 13)
        end
        PE.evalAttackHitbox = evalAttackHitbox

        -- ====================================================================
        -- 3. DEFENSE EXECUTION (Multi-Attacker Parry Window Preservation + Fresh Re-Tap)
        -- ====================================================================
        local function worldDirToKey(worldDir)
            if not worldDir or worldDir.Magnitude < 0.05 then return "S" end
            local cam = Workspace.CurrentCamera
            local hrp = getHRP()
            local basis = cam and cam.CFrame or (hrp and hrp.CFrame)
            if not basis then return "S" end
            local fwd = Vector3.new(basis.LookVector.X, 0, basis.LookVector.Z)
            local right = Vector3.new(basis.RightVector.X, 0, basis.RightVector.Z)
            if fwd.Magnitude < 0.01 or right.Magnitude < 0.01 then return "S" end
            fwd, right = fwd.Unit, right.Unit
            local d = Vector3.new(worldDir.X, 0, worldDir.Z).Unit
            local fDot, rDot = d:Dot(fwd), d:Dot(right)
            if math.abs(rDot) >= math.abs(fDot) then
                return (rDot >= 0) and "D" or "A"
            end
            return (fDot >= 0) and "W" or "S"
        end

        local function hasSpotDodge()
            local inv = ClientData and ClientData.Inventory
            if inv and type(inv.GetItem) == "function" then
                local ok, res = pcall(inv.GetItem, inv, "Spot Dodge")
                if ok and res ~= nil then return true end
            end
            return LocalPlayer:GetAttribute("HakiLessonSpotDodge") == true
        end

        local function triggerClientProfileState(char, stateName, arg1)
            if not char then return false end
            local mc = char:FindFirstChild("MainClient")
            local cpMod = mc and mc:FindFirstChild("ClientProfile")
            if not cpMod or not cpMod:IsA("ModuleScript") then return false end
            local okReq, cp = pcall(require, cpMod)
            if okReq and type(cp) == "table" and type(cp.TriggerState) == "function" then
                return pcall(cp.TriggerState, cp, stateName, arg1)
            end
            return false
        end

        local function performSmartEvadeStep(char, evadeDir, exitDist)
            if not S.parry.smartEvade or not evadeDir then return false end
            local now = os.clock()
            if (now - PE.lastEvadeStepAt) < 0.36 then return false end
            local hrp = getHRP(char)
            if not hrp then return false end
            local flatDir = Vector3.new(evadeDir.X, 0, evadeDir.Z)
            if flatDir.Magnitude < 0.05 then return false end
            flatDir = flatDir.Unit

            local stepDist = math.clamp(exitDist or 10, 6, 18)
            local params = RaycastParams.new()
            params.FilterType = Enum.RaycastFilterType.Exclude
            local entFolder = Workspace:FindFirstChild("Entities")
            params.FilterDescendantsInstances = entFolder and { char, entFolder } or { char }

            local candidates = {
                flatDir,
                Vector3.new(-flatDir.Z, 0, flatDir.X),
                Vector3.new(flatDir.Z, 0, -flatDir.X),
                -flatDir,
            }
            for _, dir in ipairs(candidates) do
                local wallHit = Workspace:Raycast(hrp.Position + Vector3.new(0, 1.5, 0), dir * stepDist, params)
                local allowed = wallHit and math.max(0, (wallHit.Position - hrp.Position).Magnitude - 2.2) or stepDist
                if allowed >= 5.0 then
                    local destXZ = hrp.Position + dir * allowed
                    local groundHit = Workspace:Raycast(destXZ + Vector3.new(0, 6, 0), Vector3.new(0, -24, 0), params)
                    if groundHit then
                        PE.lastEvadeStepAt = now
                        local targetY = math.max(hrp.Position.Y, groundHit.Position.Y + 3.2)
                        local destPos = Vector3.new(destXZ.X, targetY, destXZ.Z)
                        local look = hrp.CFrame.LookVector
                        hrp.CFrame = CFrame.lookAt(destPos, destPos + Vector3.new(look.X, 0, look.Z))
                        pcall(function()
                            hrp.AssemblyLinearVelocity = Vector3.new(dir.X * 18, 0, dir.Z * 18)
                        end)
                        return true
                    end
                end
            end
            return false
        end

        local function isPostureCritical(char)
            if not S.parry.postureSafeDodge or not char then return false end
            local p = tonumber(char:GetAttribute("Posture")) or 0
            local pm = tonumber(char:GetAttribute("PostureMax")) or 100
            return pm > 0 and (p / pm) >= 0.72
        end

        local function classifyTelegraphKind(kind, char)
            if not isCombatTelegraphKind(kind) then return nil end
            local k = string.lower(tostring(kind or "parryable"))
            if k == "unparryable" or k == "grab" or k == "crimson" or k == "blue" or k == "red" then
                return "Dodge"
            elseif k == "guardbreak" or k == "unblockable" or k == "orange" then
                if not S.parry.parryOrange or isPostureCritical(char or getChar()) then
                    return "Dodge"
                end
                return "Block"
            end
            return "Block"
        end

        local function executeDefense(actionType, attacker, sourceLabel, opts)
            if not S.live or S.unloading or not S.parry.autoParry then return false end
            local char = getChar()
            local hum = getHum(char)
            if not char or not hum or hum.Health <= 0 then return false end
            local st = char:GetAttribute("ServerState")
            if st == "Stunned" or st == "PostureBroken" or st == "KnockedDown" or st == "Unconscious" or st == "Dying" then
                pushLog("SKIP", attacker, sourceLabel, { mySt = tostring(st), note = "CC:" .. tostring(st) })
                return false
            end
            if actionType == "Dodge" and not S.parry.autoDodgeUnparryable then
                return false
            end

            local now = os.clock()
            local holdSec = math.clamp((opts and opts.holdSec) or ((S.parry.holdMs or 130) / 1000), 0.08, 0.34)

            -- Multi-attacker protection: if a FRESH parry window is ALREADY open (< 0.14s old), DO NOT drop Block!
            -- For multi-hit follow-ups (>= 0.085s old), fall through to ReTap so each kick/slash opens a fresh Perfect Parry window!
            local isMultiHit = (opts and opts.multiHit == true)
            local extCutoff = isMultiHit and 0.085 or 0.14
            if actionType == "Block" and PE.parryWindowActive and (now - PE.parryWindowStartedAt) < extCutoff then
                local extHold = math.clamp(holdSec, 0.09, 0.24)
                if opts and opts.facePos then facePosition(opts.facePos, extHold + 0.04) else faceAttacker(attacker, extHold + 0.04) end
                if attacker and PE.lastDefendCtx and PE.lastDefendCtx.attacker ~= attacker then
                    local extAct = PE.activeAnims[attacker]
                    PE.lastDefendCtx.attacker = attacker
                    PE.lastDefendCtx.source = tostring(sourceLabel or actionType)
                    PE.lastDefendCtx.animId = (opts and opts.animId) or (extAct and extAct.id) or nil
                end
                PE.blockToken = PE.blockToken + 1
                local extToken = PE.blockToken
                S.parry.parryingUntil = math.max(S.parry.parryingUntil or 0, now + extHold + 0.06)
                task.delay(extHold, function()
                    if S.live and not S.unloading and PE.blockToken == extToken then
                        PE.parryWindowActive = false
                        fireCharRemote("Block", false)
                    end
                end)
                pushLog("DEF_BLK", attacker, sourceLabel, { mySt = tostring(st), hb = opts and opts.hb, note = "ExtendWindow" })
                return true
            end

            local minGlobalGap = isMultiHit and 0.075 or 0.11
            if (now - PE.lastDefendGlobal) < minGlobalGap then return false end
            if attacker then
                local prev = PE.lastDefendByAttacker[attacker]
                local minAttGap = isMultiHit and 0.085 or 0.14
                if prev and (now - prev) < minAttGap then return false end
                PE.lastDefendByAttacker[attacker] = now
            end
            PE.lastDefendGlobal = now

            S.parry.parryingUntil = math.max(S.parry.parryingUntil or 0, now + holdSec + 0.08)
            S.parry.lastSource = tostring(sourceLabel or actionType)

            local actAnim = attacker and PE.activeAnims[attacker] or nil
            local tPos, tLen, tSpd = nil, nil, nil
            if actAnim and actAnim.track then
                pcall(function()
                    if actAnim.track.IsPlaying then
                        tPos = actAnim.track.TimePosition
                        tLen = actAnim.track.Length
                        tSpd = math.abs(actAnim.track.Speed)
                    end
                end)
            end
            local dist, fwd, side = getRelCoords(attacker)
            PE.lastDefendCtx = {
                at = now,
                attacker = attacker,
                animId = (opts and opts.animId) or (actAnim and actAnim.id) or nil,
                source = tostring(sourceLabel or actionType),
                actionType = actionType,
                dist = dist, fwd = fwd, side = side,
                hb = opts and opts.hb or "-",
            }

            if actionType == "Dodge" then
                if PE.parryWindowActive or st == "Blocking" then
                    PE.blockToken = PE.blockToken + 1
                    PE.parryWindowActive = false
                    fireCharRemote("Block", false)
                end
                S.parry.dodgeCount = S.parry.dodgeCount + 1
                local evadeDir = opts and opts.evadeDir or nil
                local exitDist = opts and opts.exitDist or 10
                local dirKey = worldDirToKey(evadeDir)

                if hasSpotDodge() then
                    if not triggerClientProfileState(char, "TriggerDodge", dirKey) then
                        fireCharRemote("Dodge", dirKey)
                    end
                else
                    local dashed = triggerClientProfileState(char, "TriggerDash", dirKey)
                    if not dashed then
                        fireCharRemote("Dash", dirKey)
                    end
                    if S.parry.smartEvade and evadeDir then
                        performSmartEvadeStep(char, evadeDir, exitDist)
                    elseif not dashed and evadeDir then
                        performSmartEvadeStep(char, evadeDir, exitDist)
                    end
                end
                pushLog("DEF_DDG", attacker, sourceLabel, {
                    animId = PE.lastDefendCtx.animId, tPos = tPos, tLen = tLen, tSpd = tSpd,
                    dist = dist, fwd = fwd, side = side, hb = opts and opts.hb, mySt = tostring(st), note = "Key:" .. dirKey,
                })
                return true
            end

            -- Block / Parry execution
            if opts and opts.facePos then facePosition(opts.facePos, holdSec + 0.04) else faceAttacker(attacker, holdSec + 0.04) end
            S.parry.parryCount = S.parry.parryCount + 1
            PE.blockToken = PE.blockToken + 1
            local myToken = PE.blockToken

            local function pressAndScheduleRelease()
                if not S.live or S.unloading or PE.blockToken ~= myToken then return end
                PE.parryWindowStartedAt = os.clock()
                PE.parryWindowActive = true
                fireCharRemote("Block", true)
                task.delay(holdSec, function()
                    if S.live and not S.unloading and PE.blockToken == myToken then
                        PE.parryWindowActive = false
                        fireCharRemote("Block", false)
                    end
                end)
            end

            local retapNote = nil
            local retapAge = isMultiHit and 0.085 or 0.14
            if (st == "Blocking" or PE.parryWindowActive) and (now - PE.parryWindowStartedAt) >= retapAge then
                -- Stale guard / multi-hit next tick -> re-tap 1 frame to open fresh Perfect Parry window!
                retapNote = "ReTap"
                PE.lastDefendCtx.at = now + 0.016
                PE.parryWindowActive = false
                fireCharRemote("Block", false)
                task.delay(0.016, pressAndScheduleRelease)
            else
                pressAndScheduleRelease()
            end

            pushLog("DEF_BLK", attacker, sourceLabel, {
                animId = PE.lastDefendCtx.animId, tPos = tPos, tLen = tLen, tSpd = tSpd,
                dist = dist, fwd = fwd, side = side, hb = opts and opts.hb, mySt = tostring(st), note = retapNote,
            })
            return true
        end

        -- Priority: ParryTrainer/QTE(4) > Telegraph/Path/Highlight(3) > AnimID(2) > GenericMelee(1)
        -- CRITICAL FIX: When priority 3 upgrades an existing AnimID without GroundTelegraph, PRESERVE the AnimID's exact front box & multi-hit!
        local function enqueueThreat(spec)
            if not S.live or S.unloading or not S.parry.autoParry then return nil end
            local now = os.clock()
            local attacker = spec.attacker
            local prio = spec.priority or 1

            if attacker then
                for i = #PE.pending, 1, -1 do
                    local ex = PE.pending[i]
                    if not ex.cancelled and ex.attacker == attacker then
                        local dt = math.abs((ex.hitAt or now) - (spec.hitAt or now))
                        if spec.attackId and ex.attackId == spec.attackId and (not spec.laneKey or ex.laneKey == spec.laneKey) then
                            if prio >= (ex.priority or 1) then
                                ex.hitAt = spec.hitAt
                                ex.actionType = spec.actionType
                                ex.source = spec.source
                                ex.priority = prio
                                if spec.hasGroundGeo then
                                    ex.range = spec.range or ex.range
                                    ex.aoe = true
                                    ex.requireFacing = false
                                end
                                ex.holdSec = spec.holdSec or ex.holdSec
                            end
                            return ex
                        elseif dt <= 0.45 and not (spec.laneKey and ex.laneKey) and not (spec.fixedPos and ex.fixedPos) then
                            if prio > (ex.priority or 1) then
                                -- Preserve exact AnimID hitbox geometry & explicit Dodge classification if new signal has NO GroundTelegraph!
                                if not spec.hasGroundGeo and ex.animId then
                                    ex.hitAt = spec.hitAt
                                    if ex.actionType ~= "Dodge" then
                                        ex.actionType = spec.actionType
                                    end
                                    ex.source = spec.source .. "(" .. tostring(ex.animName or ex.animId) .. ")"
                                    ex.priority = prio
                                    ex.holdSec = spec.holdSec or ex.holdSec
                                    return ex
                                end
                                -- Preserve multi-hit AnimID chain when GroundTelegraph upgrades hit 1!
                                if ex.multiHitsLeft and ex.multiHitsLeft > 1 and not spec.multiHits then
                                    spec.multiHits = ex.multiHitsLeft
                                    spec.multiInterval = ex.multiInterval
                                    spec.multiIntervals = ex.multiIntervals
                                end
                                ex.cancelled = true
                            elseif prio < (ex.priority or 1) then
                                return ex
                            elseif ex.animId and spec.animId and ex.animId == spec.animId and dt <= 0.22 then
                                return ex
                            end
                        end
                    end
                end
            end

            PE.nextPendingId = PE.nextPendingId + 1
            local item = {
                id = PE.nextPendingId,
                attacker = attacker,
                attackId = spec.attackId,
                laneKey = spec.laneKey,
                lane = spec.lane,
                fixedPos = spec.fixedPos,
                animId = spec.animId,
                animName = spec.animName,
                track = spec.track,
                hitFrac = spec.hitFrac,
                animStartedAt = spec.animStartedAt or now,
                fallbackSec = spec.fallbackSec or 0.35,
                hitAt = spec.hitAt or (now + (spec.fallbackSec or 0.35)),
                createdAt = now,
                actionType = spec.actionType or "Block",
                source = spec.source or "Unknown",
                priority = prio,
                range = spec.range,
                width = spec.width,
                lunge = spec.lunge or 1.6,
                isDashMove = spec.isDashMove == true,
                isChargeSkill = spec.isChargeSkill == true,
                isProjCast = spec.isProjCast == true,
                deferToProjWhenCharged = spec.deferToProjWhenCharged == true,
                projVel = spec.projVel,
                wasCharging = false,
                wasCritCharging = false,
                aoe = spec.aoe == true,
                requireFacing = spec.requireFacing ~= false,
                holdSec = spec.holdSec,
                multiHitsLeft = math.max(1, spec.multiHits or 1),
                multiInterval = spec.multiInterval or 0,
                multiIntervals = spec.multiIntervals,
                multiHitStep = 1,
                isMultiFollowup = spec.isMultiFollowup == true,
                cancelled = false,
            }
            table.insert(PE.pending, item)
            return item
        end
        PE.enqueueThreat = enqueueThreat

        -- Exact 1-Shot Empirical Impact Calibrator (Anti-Burn/DoT/Multi-Hit/Proj Poisoning!)
        local function calibrateFromEmpiricalImpact(attacker, impactClock, evKind, srcLabel)
            local act = attacker and PE.activeAnims[attacker] or nil
            if type(srcLabel) == "string" and srcLabel:sub(1, 5) == "Proj:" then
                return act and act.id or nil, nil
            end
            if not act or not act.id or not act.entry then return nil, nil end
            if act.calibratedByParry then return act.id, nil end
            if act.entry.isChargeSkill and evKind ~= "PARRY" then return act.id, nil end
            if act.calibrated then
                if evKind ~= "PARRY" then return act.id, nil end
                if act.entry.multiHits and act.entry.multiHits > 1 then return act.id, nil end
            end
            if evKind == "HIT" then
                local myChar = getChar()
                local mySt = myChar and myChar:GetAttribute("ServerState") or nil
                if mySt == "Unconscious" or mySt == "Carried" or mySt == "KnockedDown" or mySt == "Dying" then
                    return act.id, nil
                end
                local attSt = attacker:GetAttribute("ServerState")
                if attSt ~= "Attacking" and attSt ~= "CriticalAttacking" and attSt ~= "Skill" then
                    return act.id, nil
                end
            end
            local elapsed = impactClock - (act.startedAt or 0)
            if elapsed < 0.08 or elapsed > 2.4 then return act.id, nil end
            local len, spd = 0, 1
            pcall(function()
                if act.track then
                    len = act.track.Length
                    spd = math.abs(act.track.Speed)
                end
            end)
            if len and len > 0.10 and spd > 0.05 then
                local trueFrac = math.clamp((elapsed * spd) / len, 0.15, 0.86)
                local prev = PE.learned[act.id]
                local weight = (evKind == "PARRY") and 0.65 or ((evKind == "TELEGRAPH") and 0.60 or 0.45)
                local blended = prev and (prev * (1 - weight) + trueFrac * weight) or trueFrac
                setLearnedFrac(act.id, blended, evKind == "PARRY")
                act.calibrated = true
                if evKind == "PARRY" then act.calibratedByParry = true end
                return act.id, trueFrac
            end
            return act.id, nil
        end

        local function findNearestActiveAttacker(maxDist)
            local hrp = getHRP()
            if not hrp then return nil end
            local now = os.clock()
            local bestEnt, bestScore = nil, 999
            for ent, act in pairs(PE.activeAnims) do
                if ent and ent.Parent and act and act.entry and (now - (act.startedAt or 0)) <= 1.8 then
                    local pos = getModelPosition(ent)
                    if pos then
                        local d = (pos - hrp.Position).Magnitude
                        if d <= (maxDist or 26) then
                            local age = now - (act.startedAt or 0)
                            local score = d + age * 4
                            if score < bestScore then
                                bestScore = score
                                bestEnt = ent
                            end
                        end
                    end
                end
            end
            return bestEnt
        end

        -- ====================================================================
        -- 4. FRAME-SYNCED HEARTBEAT SCHEDULER
        -- ====================================================================
        addConn(RunService.Heartbeat:Connect(function()
            if not S.live or S.unloading or E.FourBluesLoadEpoch ~= loadEpoch then return end
            flushSavedCalibrations(false)
            if #PE.pending == 0 then return end
            if not S.parry.autoParry then
                table.clear(PE.pending)
                return
            end

            local now = os.clock()
            local pingSec = S.parry.pingComp and getPingSec() or 0
            local leadSec = math.clamp(((S.parry.leadMs or 65) / 1000) + (pingSec * 0.52), 0.035, 0.34)
            local char = getChar()
            local myState = char and char:GetAttribute("ServerState") or nil
            local hrp = getHRP(char)

            local i = 1
            while i <= #PE.pending do
                local item = PE.pending[i]
                local remove = false
                local curSpd = 1

                if item.cancelled then
                    remove = true
                elseif item.attacker and not isAttackerAliveAndActive(item.attacker) then
                    remove = true
                else
                    -- Global SkillCharge + HoldingCritical + BombBodyGlow hold-until-release!
                    local isSkillChg = (item.attacker and item.attacker:GetAttribute("SkillCharge") == true) or false
                    local isCritChg = (item.attacker and item.attacker:GetAttribute("HoldingCritical") == true) or false
                    local isGlowChg = (item.attacker and item.animId == "111933184671641" and (PE.bombBodyGlowUntil[item.attacker] or 0) > now) or false
                    local isChargingNow = isSkillChg or isCritChg or isGlowChg
                    if isChargingNow then
                        item.wasCharging = true
                        if isCritChg then item.wasCritCharging = true end
                        item.hitAt = now + 0.24
                    elseif item.wasCharging then
                        item.wasCharging = false
                        local releaseDelay = item.wasCritCharging and 0.10 or 0.045
                        item.wasCritCharging = false
                        local aPos = item.attacker and getModelPosition(item.attacker) or nil
                        local distNow = (aPos and hrp) and (aPos - hrp.Position).Magnitude or 0
                        if item.deferToProjWhenCharged and distNow > 16 then
                            -- Charged Flying Dragon Blaze uses a Bezier homing dragon: let Proj tracker handle exact arrival!
                            remove = true
                        else
                            local travel = (item.projVel and distNow > 0) and math.clamp(distNow / math.max(20, item.projVel), 0, 0.45) or 0
                            item.hitAt = now + releaseDelay + travel
                            item.priority = math.max(item.priority, 3)
                        end
                    end

                    if not remove and item.track then
                        local playing, tPos, tLen, tSpd = false, 0, 0, 1
                        pcall(function()
                            playing = item.track.IsPlaying
                            tPos = item.track.TimePosition
                            tLen = item.track.Length
                            tSpd = math.abs(item.track.Speed)
                        end)
                        if not playing and not item.isMultiFollowup then
                            local keepForFlight = (item.projVel ~= nil) and ((item.hitAt - now) > -0.04) and ((item.hitAt - now) <= 0.45)
                            if not keepForFlight then
                                remove = true
                            end
                        elseif playing then
                            curSpd = math.max(0.4, tSpd)
                            if not isChargingNow and item.priority < 3 and item.hitFrac and tLen > 0.10 and tSpd > 0.05 and not item.isMultiFollowup then
                                local frac = PE.learned[item.animId] or item.hitFrac
                                local travel = 0
                                if item.projVel and item.attacker and hrp then
                                    local aPos = getModelPosition(item.attacker)
                                    if aPos then
                                        travel = math.clamp((aPos - hrp.Position).Magnitude / math.max(20, item.projVel), 0, 0.45)
                                    end
                                end
                                item.hitAt = now + (((tLen * frac) - tPos) / tSpd) + travel
                            end
                        end
                    end
                end

                if not remove then
                    local rem = item.hitAt - now
                    if rem < -0.14 or (now - item.createdAt) > 6.5 then
                        remove = true
                    else
                        local function checkHit(predRem)
                            if item.lane and hrp then
                                local inL, evDir, exDist = evalGroundLane(item.lane, hrp.Position)
                                return inL, evDir, "Path", exDist
                            end
                            if item.fixedPos and hrp then
                                local rel = hrp.Position - item.fixedPos
                                local flat = Vector3.new(rel.X, 0, rel.Z)
                                local d = flat.Magnitude
                                local r = item.range or 14
                                local inZone = (d <= r) and (math.abs(rel.Y) <= 18)
                                local evDir = (d > 0.05) and flat.Unit or Vector3.new(0, 0, 1)
                                return inZone, evDir, "FixedZone", math.clamp((r - d) + 4.5, 6, 18)
                            end
                            local inB, evDir, hbTag, _, exDist = evalAttackHitbox(
                                item.attacker, item.range, item.aoe, item.requireFacing, item.width, predRem, item.lunge, item.isDashMove
                            )
                            return inB, evDir, hbTag, exDist
                        end

                        -- Pre-impact M1 yield (~0.36s ahead) & Early ShiftLock-proof 360° pre-face (~65ms before Block!)
                        if rem <= 0.36 and rem > -0.05 then
                            local inBox = checkHit(math.max(0, rem))
                            if inBox then
                                if S.parry.pauseM1ForParry then
                                    S.parry.parryingUntil = math.max(S.parry.parryingUntil or 0, item.hitAt + 0.12)
                                end
                                if S.parry.autoFace and item.actionType == "Block" and rem <= (leadSec + 0.065) then
                                    if item.fixedPos then
                                        facePosition(item.fixedPos, math.max(0.16, rem + 0.10))
                                    elseif item.attacker then
                                        faceAttacker(item.attacker, math.max(0.16, rem + 0.10))
                                    end
                                end
                            end
                        end

                        if rem <= leadSec then
                            local canDeferForIdle = (myState == "Attacking" or myState == "CriticalAttacking") and rem > -0.015
                            if not canDeferForIdle then
                                local inBox, evadeDir, hbTag, exitDist = checkHit(math.max(0, rem))
                                if inBox then
                                    local act = item.actionType
                                    if item.attacker and item.attackId and item.attacker:GetAttribute("TelegraphAttackId") == item.attackId then
                                        local liveKind = item.attacker:GetAttribute("TelegraphKind")
                                        if type(liveKind) == "string" and liveKind ~= "" then
                                            local liveAct = classifyTelegraphKind(liveKind, char)
                                            if liveAct == "Dodge" then act = "Dodge" end
                                        end
                                    end
                                    if act == "Block" and item.source and string.find(item.source, "Guardbreak", 1, true) and isPostureCritical(char) then
                                        act = "Dodge"
                                    end
                                    local isMultiChain = item.isMultiFollowup or (item.multiHitsLeft > 1)
                                    local rawInt = (item.multiIntervals and item.multiIntervals[item.multiHitStep]) or item.multiInterval
                                    local scaledInt = (rawInt and rawInt > 0.08) and math.clamp(rawInt / curSpd, 0.11, 0.65) or 0
                                    local defHold = item.holdSec
                                    if isMultiChain and scaledInt > 0 then
                                        defHold = math.min((S.parry.holdMs or 130) / 1000, math.max(0.08, scaledInt - 0.045))
                                    end
                                    local fired = executeDefense(act, item.attacker, item.source, {
                                        holdSec = defHold,
                                        facePos = item.fixedPos,
                                        evadeDir = evadeDir,
                                        exitDist = exitDist,
                                        animId = item.animId,
                                        hb = hbTag,
                                        multiHit = isMultiChain,
                                    })
                                    if fired then
                                        if item.multiHitsLeft > 1 and scaledInt > 0 then
                                            item.multiHitsLeft = item.multiHitsLeft - 1
                                            item.multiHitStep = (item.multiHitStep or 1) + 1
                                            item.isMultiFollowup = true
                                            -- Anchor next hit to previous impact time (NOT now + scaledInt, which drifted earlier by leadSec per hit!)
                                            item.hitAt = math.max(now + 0.04, item.hitAt + scaledInt)
                                            item.holdSec = math.min((S.parry.holdMs or 130) / 1000, math.max(0.08, scaledInt - 0.045))
                                        else
                                            remove = true
                                        end
                                    elseif rem <= -0.02 then
                                        remove = true
                                    end
                                elseif rem <= 0.01 then
                                    local d, f, s = getRelCoords(item.attacker)
                                    pushLog("SKIP", item.attacker, item.source, { animId = item.animId, dist = d, fwd = f, side = s, hb = hbTag, mySt = tostring(myState), note = hbTag })
                                    remove = true
                                end
                            end
                        end
                    end
                end

                if remove then
                    table.remove(PE.pending, i)
                else
                    i = i + 1
                end
            end
        end))

        -- ====================================================================
        -- 5. HOOKS: CharacterEffects + LastTimeDamaged Empirical Calibrator + Entity Watchers
        -- ====================================================================
        local function installHooks()
            -- Watch LocalPlayer's LastTimeDamaged for EXACT server hit timestamp calibration & HIT logging!
            local function attachMyCharImpactWatcher(char)
                if not char then return end
                addConn(char:GetAttributeChangedSignal("LastTimeDamaged"):Connect(function()
                    if not S.live or S.unloading or E.FourBluesLoadEpoch ~= loadEpoch then return end
                    local ltd = char:GetAttribute("LastTimeDamaged")
                    if type(ltd) ~= "number" then return end
                    local impactClock = serverToClock(ltd) or os.clock()
                    local mySt = tostring(char:GetAttribute("ServerState") or "-")
                    local recentDef = PE.lastDefendCtx and (os.clock() - PE.lastDefendCtx.at) <= 0.85
                    local att = (PE.lastDefendCtx and (os.clock() - PE.lastDefendCtx.at) <= 0.6 and PE.lastDefendCtx.attacker)
                        or findNearestActiveAttacker(26)
                    local attSt = att and att:GetAttribute("ServerState") or nil
                    local isDowned = (mySt == "Unconscious" or mySt == "Carried" or mySt == "Dying")
                    local isAttIdle = (att ~= nil and attSt ~= "Attacking" and attSt ~= "CriticalAttacking" and attSt ~= "Skill")
                    if isDowned or (isAttIdle and not recentDef) then
                        -- Burn / AzureBurn / Bleed DoT tick or downed damage — never calibrate or pollute HIT stats!
                        return
                    end
                    local animId, trueFrac = calibrateFromEmpiricalImpact(att, impactClock, "HIT", PE.lastDefendCtx and PE.lastDefendCtx.source)
                    local deltaMs = nil
                    local note = "Unblocked"
                    if recentDef then
                        deltaMs = (impactClock - PE.lastDefendCtx.at) * 1000
                        note = (deltaMs > 160) and "TooEarly" or ((deltaMs < -15) and "TooLate" or "Pierced")
                    end
                    local d, f, s = getRelCoords(att)
                    local act = att and PE.activeAnims[att] or nil
                    local srcName = (act and act.entry and act.entry.name) or (PE.lastDefendCtx and PE.lastDefendCtx.source) or "HitTaken"
                    pushLog("HIT", att, srcName, {
                        animId = animId or "-",
                        frac = trueFrac and (math.floor(trueFrac * 1000) / 1000) or nil,
                        deltaMs = deltaMs,
                        dist = d, fwd = f, side = s,
                        mySt = mySt,
                        note = note,
                    })
                end))
            end
            if LocalPlayer.Character then attachMyCharImpactWatcher(LocalPlayer.Character) end
            addConn(LocalPlayer.CharacterAdded:Connect(function(c)
                if S.live and not S.unloading then attachMyCharImpactWatcher(c) end
            end))

            -- Layer 1: CharacterEffects Hook
            local ceMod = ReplicatedStorage:FindFirstChild("Modules")
                and ReplicatedStorage.Modules:FindFirstChild("Effects")
                and ReplicatedStorage.Modules.Effects:FindFirstChild("CharacterEffects")
            if ceMod and not S.hookedCE then
                local okCE, CE = pcall(require, ceMod)
                if okCE and type(CE) == "table" then
                    local orig = {}
                    S.hookedCE = { mod = CE, orig = orig }

                    local function wrap(name, handler, alwaysRun)
                        if type(CE[name]) ~= "function" then return end
                        orig[name] = CE[name]
                        CE[name] = function(model, a2, a3, a4, ...)
                            if S.live and not S.unloading and (alwaysRun or (S.parry.autoParry and S.parry.parryEffects)) then
                                pcall(handler, model, a2, a3, a4)
                            end
                            return orig[name](model, a2, a3, a4, ...)
                        end
                    end

                    local function scheduleFromEffect(model, actionType, estDurSec, label, forceAoE, maxAttrDelta, forceDash)
                        if not model or model == getChar() or not actionType then return end
                        local srvNow = Workspace:GetServerTimeNow()
                        local hasGeo = forceAoE or hasFreshGroundTelegraph(model)
                        local activeUntil = model:GetAttribute("TelegraphActiveUntil")
                        local v2 = (type(activeUntil) == "number") and (activeUntil - srvNow) or nil
                        local useAttr = (v2 ~= nil and v2 > 0 and v2 <= (maxAttrDelta or 2.6))
                        local hitAt = useAttr and serverToClock(activeUntil) or (os.clock() + estDurSec)
                        local atkId = model:GetAttribute("TelegraphAttackId")

                        -- CRITICAL FIX: Inherit active AnimID's exact Front Box when NO GroundTelegraph is present!
                        local actAnim = PE.activeAnims[model]
                        local entry = actAnim and actAnim.entry or nil
                        local gtRange = tonumber(model:GetAttribute("GroundTelegraphRange")) or 0
                        local rng = hasGeo and math.max(S.parry.range or 28, gtRange + 6) or (entry and entry.range or 9.8)
                        local wid = (not hasGeo and entry and entry.width) or 7.0
                        local lunge = (not hasGeo and entry and entry.lunge) or 1.8
                        local isAoe = hasGeo or (entry and entry.aoe == true) or false
                        local isDash = forceDash or (not hasGeo and entry and entry.isDashMove == true) or false

                        if useAttr then
                            calibrateFromEmpiricalImpact(model, hitAt, "TELEGRAPH")
                        end
                        enqueueThreat({
                            attacker = model,
                            attackId = atkId,
                            animId = actAnim and actAnim.id or nil,
                            animName = entry and entry.name or nil,
                            hitAt = hitAt,
                            actionType = actionType,
                            source = label,
                            priority = 3,
                            hasGroundGeo = hasGeo,
                            range = rng,
                            width = wid,
                            lunge = lunge,
                            isDashMove = isDash,
                            aoe = isAoe,
                            requireFacing = not isAoe,
                        })
                    end

                    -- Empirical WhiteHighlight timing + Mink Bristle suppression + Crit M1-flash guard:
                    wrap("WhiteHighlight", function(model, duration)
                        if not model or model == getChar() then return end
                        local now = os.clock()
                        if (PE.bristleStanceUntil[model] or 0) > now then return end
                        local actAnim = PE.activeAnims[model]
                        local actE = actAnim and actAnim.entry or nil
                        if actAnim and actAnim.id == "140378500923125" then return end
                        local fxFolder = Workspace:FindFirstChild("Effects")
                        local mFx = fxFolder and fxFolder:FindFirstChild(model.Name)
                        if mFx and mFx:FindFirstChild("BristleStance") then return end

                        local mState = model:GetAttribute("ServerState") or ""
                        local hasGT = hasFreshGroundTelegraph(model)
                        if not hasGT and mState ~= "Attacking" and mState ~= "CriticalAttacking" and mState ~= "Skill" then return end
                        local rawDur = (type(duration) == "number" and duration > 0.03) and duration or 0.40
                        if rawDur >= 0.85 and not hasGT and mState ~= "Skill" then return end
                        local isM1Flash = (mState == "Attacking" and rawDur <= 0.28 and not hasGT and not (actE and actE.kind == "Crit"))
                        local estDur = isM1Flash and (rawDur * 0.38) or (rawDur * 0.80)
                        scheduleFromEffect(model, "Block", estDur, isM1Flash and "WhiteFlash:M1" or "WhiteFlash:Skill", false, rawDur + 0.15)
                    end)

                    wrap("TelegraphGlint", function(model, kind, duration)
                        local kStr = tostring(kind or (model and model:GetAttribute("TelegraphKind")) or "Parryable")
                        local act = classifyTelegraphKind(kStr)
                        if not act then return end
                        local dur = (type(duration) == "number" and duration > 0.03) and duration or 0.35
                        scheduleFromEffect(model, act, dur, "Glint:" .. kStr, false, dur + 0.08)
                    end)

                    wrap("OrangeHighlight", function(model, duration)
                        local rawDur = (type(duration) == "number" and duration > 0.03) and duration or 0.40
                        scheduleFromEffect(model, classifyTelegraphKind("Guardbreak"), rawDur * 0.72, "OrangeFlash", false, rawDur + 0.15)
                    end)

                    wrap("CrimsonHighlight", function(model, duration)
                        local rawDur = (type(duration) == "number" and duration > 0.03) and duration or 0.40
                        scheduleFromEffect(model, "Dodge", rawDur * 0.65, "CrimsonUnparry", false, rawDur + 0.15)
                    end)

                    wrap("BlueHighlight", function(model, duration)
                        local rawDur = (type(duration) == "number" and duration > 0.03) and duration or 0.40
                        scheduleFromEffect(model, "Dodge", rawDur * 0.62, "BlueGrab", false, rawDur + 0.15)
                    end)

                    wrap("RedExclaim", function(model)
                        scheduleFromEffect(model, "Dodge", 0.14, "RedExclaim", false, 0.25)
                    end)

                    wrap("RedHighlight", function(model)
                        scheduleFromEffect(model, "Dodge", 0.14, "RedFlash", false, 0.25)
                    end)

                    wrap("LightHighlight", function(model, duration)
                        if not model or model == getChar() then return end
                        local mState = model:GetAttribute("ServerState") or ""
                        if mState ~= "Skill" and not hasFreshGroundTelegraph(model) then return end
                        local hrp = getHRP()
                        local aPos = getModelPosition(model)
                        if hrp and aPos and (aPos - hrp.Position).Magnitude > 36 then return end
                        local rawDur = (type(duration) == "number" and duration > 0.03) and duration or 0.35
                        local estDur = math.clamp(rawDur * 0.30, 0.08, 0.16)
                        scheduleFromEffect(model, "Block", estDur, "DF:LightFlash", false, rawDur + 0.15, true)
                    end)

                    wrap("FlameHighlight", function(model, duration)
                        if not model or model == getChar() then return end
                        local mState = model:GetAttribute("ServerState") or ""
                        if mState ~= "Skill" and not hasFreshGroundTelegraph(model) then return end
                        local rawDur = (type(duration) == "number" and duration > 0.03) and duration or 0.60
                        local estDur = math.clamp(rawDur * 0.55, 0.18, 0.36)
                        scheduleFromEffect(model, "Block", estDur, "DF:FlameFlash", false, rawDur + 0.15)
                    end)

                    -- GeppoCounter exact 0.50s LockOn & GeppoCounter2 post-teleport kick!
                    wrap("GeppoCounter", function(attacker, target)
                        if target == getChar() and attacker and attacker ~= target then
                            enqueueThreat({
                                attacker = attacker,
                                hitAt = os.clock() + 0.50,
                                actionType = "Block",
                                source = "CE:GeppoCounterLock",
                                priority = 4,
                                hasGroundGeo = true,
                                range = 120,
                                aoe = true,
                                requireFacing = false,
                            })
                        end
                    end)

                    wrap("GeppoCounter2", function(attacker, targetPos)
                        if attacker and attacker ~= getChar() and typeof(targetPos) == "Vector3" then
                            local hrp = getHRP()
                            if hrp and (targetPos - hrp.Position).Magnitude <= 14 then
                                enqueueThreat({
                                    attacker = attacker,
                                    fixedPos = targetPos,
                                    hitAt = os.clock() + 0.16,
                                    actionType = "Block",
                                    source = "CE:GeppoCounterKick",
                                    priority = 4,
                                    hasGroundGeo = true,
                                    range = 14,
                                    aoe = true,
                                    requireFacing = false,
                                })
                            end
                        end
                    end)

                    -- CLOSED-LOOP FEEDBACK + PARRY LOGGING
                    wrap("Parry", function(model)
                        if model ~= getChar() then return end
                        local now = os.clock()
                        local impactClock = now - (getPingSec() * 0.5)
                        S.parry.perfectParryCount = (S.parry.perfectParryCount or 0) + 1
                        -- Instantly release Block & face lock & zero cooldowns so multi-hit / Phase 2 / 3-bandit chains NEVER drop!
                        PE.blockToken = PE.blockToken + 1
                        PE.parryWindowActive = false
                        releaseFaceLock()
                        fireCharRemote("Block", false)
                        PE.lastDefendGlobal = 0
                        table.clear(PE.lastDefendByAttacker)

                        local ctx = PE.lastDefendCtx
                        local att = (ctx and (now - ctx.at) <= 0.6 and ctx.attacker) or findNearestActiveAttacker(24)
                        -- Phase-lock any pending multi-hit chain from this attacker to exact observed parry impact!
                        if att then
                            for _, pend in ipairs(PE.pending) do
                                if not pend.cancelled and pend.attacker == att and pend.isMultiFollowup then
                                    local prevStep = math.max(1, (pend.multiHitStep or 2) - 1)
                                    local rInt = (pend.multiIntervals and pend.multiIntervals[prevStep]) or pend.multiInterval
                                    if rInt and rInt > 0.08 then
                                        local pSpd = 1
                                        if pend.track then
                                            pcall(function()
                                                if pend.track.IsPlaying then pSpd = math.max(0.4, math.abs(pend.track.Speed)) end
                                            end)
                                        end
                                        local sInt = math.clamp(rInt / pSpd, 0.11, 0.65)
                                        pend.hitAt = math.max(now + 0.03, impactClock + sInt)
                                    end
                                end
                            end
                        end
                        local animId, trueFrac = calibrateFromEmpiricalImpact(att, impactClock, "PARRY", ctx and ctx.source)
                        local deltaMs = (ctx and (now - ctx.at) <= 0.6) and ((impactClock - ctx.at) * 1000) or nil
                        local d, f, s = getRelCoords(att)
                        pushLog("PARRY", att, (ctx and ctx.source) or "PerfectParry", {
                            animId = animId or (ctx and ctx.animId) or "-",
                            frac = trueFrac and (math.floor(trueFrac * 1000) / 1000) or nil,
                            deltaMs = deltaMs,
                            dist = d, fwd = f, side = s,
                            hb = ctx and ctx.hb or "-",
                            mySt = "Parried",
                        })
                    end, true)

                    wrap("PerfectEvade", function(model)
                        if model ~= getChar() then return end
                        local now = os.clock()
                        S.parry.perfectEvadeCount = (S.parry.perfectEvadeCount or 0) + 1
                        PE.lastDefendGlobal = 0
                        local ctx = PE.lastDefendCtx
                        pushLog("EVADE", ctx and ctx.attacker, (ctx and ctx.source) or "PerfectEvade", {
                            animId = ctx and ctx.animId or "-",
                            deltaMs = ctx and ((now - ctx.at) * 1000) or nil,
                            mySt = "Evaded",
                        })
                    end, true)

                    local function onNormalBlock(model)
                        if model ~= getChar() then return end
                        local now = os.clock()
                        local impactClock = now - (getPingSec() * 0.5)
                        local ctx = PE.lastDefendCtx
                        local att = (ctx and (now - ctx.at) <= 0.6 and ctx.attacker) or findNearestActiveAttacker(24)
                        local animId, trueFrac = calibrateFromEmpiricalImpact(att, impactClock, "BLOCK", ctx and ctx.source)
                        local deltaMs = (ctx and (now - ctx.at) <= 0.6) and ((impactClock - ctx.at) * 1000) or nil
                        local d, f, s = getRelCoords(att)
                        pushLog("BLOCK", att, (ctx and ctx.source) or "NormalBlock", {
                            animId = animId or (ctx and ctx.animId) or "-",
                            frac = trueFrac and (math.floor(trueFrac * 1000) / 1000) or nil,
                            deltaMs = deltaMs,
                            dist = d, fwd = f, side = s,
                            hb = ctx and ctx.hb or "-",
                            mySt = "Blocking",
                            note = (deltaMs and deltaMs > 120) and "Early" or "Guarded",
                        })
                    end
                    wrap("SlashBlock", onNormalBlock, true)
                    wrap("BluntBlock", onNormalBlock, true)
                end
            end

            -- Layer 2 & Layer 3: Entity Animator + GroundTelegraph + GroundTelegraphPath + Melee Fallback
            local function hookEntityAnimator(model, animator)
                if not animator or PE.watchedAnimators[animator] then return end
                PE.watchedAnimators[animator] = true

                addConn(animator.AnimationPlayed:Connect(function(track)
                    if not S.live or S.unloading or E.FourBluesLoadEpoch ~= loadEpoch then return end
                    if model == getChar() then return end
                    local animObj = track and track.Animation
                    local idStr = extractAnimId(animObj and animObj.AnimationId)
                    if not idStr then return end

                    local entry = PE.animDb[idStr]
                    -- CRITICAL FIX: NEVER overwrite PE.activeAnims[model] with Idle/Walk/Stun/Deflected!
                    if not entry then return end

                    -- Shared Fox/AuroraFox Jump vs Leap/Pounce guard (81263191190957): skip non-combat jumps!
                    if entry.requireSkillState then
                        local mSt = model:GetAttribute("ServerState")
                        if mSt ~= "Skill" and mSt ~= "Attacking" then return end
                    end
                    -- String Sky Strings mobility swing (127501657500225) sets FlightStyleVisual: skip mobility swings!
                    if idStr == "127501657500225" and model:GetAttribute("FlightStyleVisual") ~= nil then return end

                    local now = os.clock()
                    PE.activeAnims[model] = { id = idStr, track = track, startedAt = now, entry = entry }

                    if not (S.parry.autoParry and S.parry.animParry) then return end
                    if not isAttackerAliveAndActive(model) then return end

                    local effRange = entry.range or 9.2
                    local effWidth = entry.width or 6.6
                    local effMultiHits = entry.multiHits or 1
                    local effAction = entry.action or "Block"
                    -- Barrier Knuckles (BarrierFists): all non-skill M1s are unparryable -> Dodge!
                    if not entry.isSkill and model:GetAttribute("BarrierFists") ~= nil then
                        effAction = "Dodge"
                    end
                    -- Conqueror Spirit Domination exact tier radius from Charge/ChargeTier hook!
                    if idStr == "134740688999402" and PE.conqChargeRadius[model] then
                        effRange = PE.conqChargeRadius[model]
                        effWidth = effRange
                    end
                    -- Lunarian Eclipse Crown amplifiers!
                    local crownUntil = tonumber(model:GetAttribute("EclipseCrownUntil")) or 0
                    if crownUntil > Workspace:GetServerTimeNow() then
                        if idStr == "139456651841091" then
                            effRange = 44.0
                            effWidth = 24.0
                        elseif idStr == "83791015420504" then
                            effRange = 21.5
                            effWidth = 21.5
                        elseif idStr == "97270859778003" then
                            effMultiHits = 8
                        end
                    end

                    local hrp = getHRP()
                    local aPos = getModelPosition(model)
                    local checkR = math.max(effRange, S.parry.range or 28) + (entry.lunge or 2) + 12
                    if not hrp or not aPos or (aPos - hrp.Position).Magnitude > checkR then return end

                    local tLen, tSpd = 0, 1
                    pcall(function()
                        tLen = track.Length
                        tSpd = math.abs(track.Speed)
                    end)
                    -- Universal M1 rule: unlearned melee M1s impact around ~0.39s-0.42s; precision & Gun M1s keep exact frac!
                    local frac = PE.learned[idStr]
                    if not frac then
                        if entry.precision then
                            frac = entry.hitFrac or 0.50
                        elseif (not entry.isSkill) and entry.kind == "M1" and tLen > 0.25 then
                            frac = math.clamp((entry.fallbackSec or 0.40) / tLen, 0.36, 0.72)
                        else
                            frac = entry.hitFrac or 0.56
                        end
                    end
                    local travel = 0
                    if entry.projVel and hrp and aPos then
                        travel = math.clamp((aPos - hrp.Position).Magnitude / math.max(20, entry.projVel), 0, 0.45)
                    end
                    local estSec = ((tLen > 0.10 and tSpd > 0.05)
                        and ((tLen * frac) / tSpd)
                        or (entry.fallbackSec or 0.39)) + travel

                    PE.lastAnimSeen = entry.name or idStr
                    enqueueThreat({
                        attacker = model,
                        animId = idStr,
                        animName = entry.name,
                        track = track,
                        hitFrac = frac,
                        animStartedAt = now,
                        fallbackSec = estSec,
                        hitAt = now + estSec,
                        actionType = effAction,
                        source = "Anim:" .. tostring(entry.name or idStr),
                        priority = 2,
                        hasGroundGeo = false,
                        range = effRange,
                        width = effWidth,
                        lunge = entry.lunge or 1.6,
                        isDashMove = entry.isDashMove == true,
                        isChargeSkill = entry.isChargeSkill == true,
                        isProjCast = entry.isProjCast == true,
                        deferToProjWhenCharged = entry.deferToProjWhenCharged == true,
                        projVel = entry.projVel,
                        aoe = entry.aoe == true,
                        requireFacing = not entry.aoe,
                        multiHits = effMultiHits,
                        multiInterval = entry.multiInterval or 0,
                        multiIntervals = entry.multiIntervals,
                    })
                end))
            end

            local function handleEntityTelegraph(model)
                if not S.live or S.unloading or not S.parry.autoParry or not S.parry.parryTelegraph then return end
                local kind = tostring(model:GetAttribute("TelegraphKind") or "Parryable")
                local act = classifyTelegraphKind(kind)
                if not act then return end
                local activeUntil = model:GetAttribute("TelegraphActiveUntil")
                local flashAt = model:GetAttribute("TelegraphFlashAt")
                local targetTs = (type(activeUntil) == "number" and activeUntil > 0) and activeUntil
                    or ((type(flashAt) == "number" and flashAt > 0) and flashAt or nil)
                if not targetTs then return end

                local hitAt = serverToClock(targetTs)
                if not hitAt then return end
                local rem = hitAt - os.clock()
                if rem < -0.05 or rem > 3.0 then return end

                local atkId = model:GetAttribute("TelegraphAttackId")
                local gtRange = tonumber(model:GetAttribute("GroundTelegraphRange")) or 0
                local checkRange = math.max(S.parry.range or 28, gtRange + 16)
                local hrp = getHRP()
                local aPos = getModelPosition(model)
                if not hrp or not aPos or (aPos - hrp.Position).Magnitude > checkRange then return end

                local hasGeo = hasFreshGroundTelegraph(model)
                local actAnim = PE.activeAnims[model]
                local entry = actAnim and actAnim.entry or nil
                local holdUntil = serverToClock(model:GetAttribute("TelegraphHoldUntil"))
                local holdSec = (holdUntil and holdUntil > hitAt)
                    and math.clamp(holdUntil - hitAt + 0.08, 0.12, 0.34)
                    or nil

                calibrateFromEmpiricalImpact(model, hitAt, "TELEGRAPH")
                enqueueThreat({
                    attacker = model,
                    attackId = atkId,
                    animId = actAnim and actAnim.id or nil,
                    animName = entry and entry.name or nil,
                    hitAt = hitAt,
                    actionType = act,
                    source = "Telegraph:" .. kind,
                    priority = 3,
                    hasGroundGeo = hasGeo,
                    range = hasGeo and math.max(S.parry.range or 28, gtRange + 6) or (entry and entry.range or 10.5),
                    width = (not hasGeo and entry and entry.width) or 7.2,
                    lunge = (not hasGeo and entry and entry.lunge) or 2.0,
                    isDashMove = (not hasGeo and entry and entry.isDashMove == true) or false,
                    aoe = hasGeo or (entry and entry.aoe == true) or false,
                    requireFacing = not (hasGeo or (entry and entry.aoe == true)),
                    holdSec = holdSec,
                })
            end

            local function handleEntityGroundPath(model)
                if not S.live or S.unloading or not S.parry.autoParry or not S.parry.parryTelegraph then return end
                local kind = tostring(model:GetAttribute("TelegraphKind") or "Parryable")
                local act = classifyTelegraphKind(kind)
                if not act then return end
                local lanes = parseGroundPath(model)
                if not lanes then return end
                local atkId = model:GetAttribute("TelegraphAttackId")
                local now = os.clock()
                for idx, lane in ipairs(lanes) do
                    local hitAt = serverToClock(lane.hitAtServer)
                    if hitAt and (hitAt - now) >= -0.04 and (hitAt - now) <= 3.5 then
                        enqueueThreat({
                            attacker = model,
                            attackId = atkId,
                            laneKey = lane.key ~= "" and lane.key or tostring(idx),
                            lane = lane,
                            hitAt = hitAt,
                            actionType = act,
                            source = "Path:" .. kind,
                            priority = 3,
                            hasGroundGeo = true,
                            aoe = true,
                            requireFacing = false,
                        })
                    end
                end
            end

            local function watchEntityForParry(model)
                if not model or model == getChar() or PE.watchedEntities[model] then return end
                if not model:IsA("Model") then return end
                PE.watchedEntities[model] = true

                local hum = model:FindFirstChildOfClass("Humanoid")
                local anim = hum and hum:FindFirstChildOfClass("Animator")
                if anim then hookEntityAnimator(model, anim) end
                addConn(model.DescendantAdded:Connect(function(desc)
                    if S.live and not S.unloading and desc:IsA("Animator") then
                        hookEntityAnimator(model, desc)
                    end
                end))

                addConn(model:GetAttributeChangedSignal("TelegraphActiveUntil"):Connect(function()
                    handleEntityTelegraph(model)
                end))
                addConn(model:GetAttributeChangedSignal("TelegraphFlashAt"):Connect(function()
                    handleEntityTelegraph(model)
                end))
                addConn(model:GetAttributeChangedSignal("TelegraphKind"):Connect(function()
                    handleEntityTelegraph(model)
                end))
                addConn(model:GetAttributeChangedSignal("GroundTelegraphPath"):Connect(function()
                    handleEntityGroundPath(model)
                end))

                -- Layer 3 Fallback: Generic ServerState swing (low priority=1, only fires if unknown AnimID & not charging!)
                addConn(model:GetAttributeChangedSignal("ServerState"):Connect(function()
                    if not S.live or S.unloading or not S.parry.autoParry or not S.parry.parryMelee then return end
                    local state = model:GetAttribute("ServerState")
                    if state ~= "Attacking" and state ~= "CriticalAttacking" and state ~= "Skill" then return end
                    if not isAttackerAliveAndActive(model) then return end
                    if state == "Skill" and model:GetAttribute("SkillCharge") == true then return end
                    if state == "CriticalAttacking" and model:GetAttribute("HoldingCritical") == true then return end
                    local actNow = PE.activeAnims[model]
                    if actNow and actNow.entry and (os.clock() - (actNow.startedAt or 0)) <= 0.65 then
                        if state == "Skill" and actNow.entry.isSkill then return end
                        if state == "Attacking" and not actNow.entry.isSkill then return end
                    end

                    local mRange = (state == "Skill") and (S.parry.range or 18) or 9.6
                    local hrp = getHRP()
                    local aPos = getModelPosition(model)
                    if not hrp or not aPos or (aPos - hrp.Position).Magnitude > (mRange + 6) then return end

                    local windupMs = (state == "CriticalAttacking") and (S.parry.critWindupMs or 420)
                        or (state == "Skill" and 400 or (S.parry.m1WindupMs or 360))
                    enqueueThreat({
                        attacker = model,
                        hitAt = os.clock() + math.max(0.12, windupMs / 1000),
                        actionType = "Block",
                        source = "Fallback:" .. state,
                        priority = 1,
                        hasGroundGeo = false,
                        range = mRange,
                        width = 6.8,
                        lunge = (state == "CriticalAttacking" or state == "Skill") and 4.5 or 1.6,
                        isDashMove = (state == "CriticalAttacking"),
                        aoe = (state == "Skill"),
                        requireFacing = (state ~= "Skill"),
                    })
                end))
            end

            -- Layer 3b: Comprehensive SkillEffects / CriticalEffects / MobEffects / MobSkills Hooks
            -- All hooked functions are stored in S.hookedSkillFx and 100% restored in Unload().
            local function installExtraEffectHooks()
                if S.hookedSkillFx then return end
                local modsRoot = ReplicatedStorage:FindFirstChild("Modules")
                if not modsRoot then return end
                local hooked = {}

                local function findMod(root, ...)
                    local cur = root
                    for i = 1, select("#", ...) do
                        if not cur then return nil end
                        local seg = select(i, ...)
                        if type(seg) ~= "string" then return nil end
                        cur = cur:FindFirstChild(seg)
                    end
                    return (cur and cur:IsA("ModuleScript")) and cur or nil
                end

                local function hookModFn(modInst, fnName, handler, alwaysWhenLive)
                    pcall(function()
                        if not modInst then return end
                        local okM, tbl = pcall(require, modInst)
                        if not okM or type(tbl) ~= "table" or type(tbl[fnName]) ~= "function" then return end
                        local origFn = tbl[fnName]
                        table.insert(hooked, { mod = tbl, fnName = fnName, orig = origFn })
                        tbl[fnName] = function(...)
                            if S.live and not S.unloading and (alwaysWhenLive or (S.parry.autoParry and S.parry.parryEffects)) then
                                pcall(handler, ...)
                            end
                            return origFn(...)
                        end
                    end)
                end

                local function cancelByAttackId(atkId)
                    if atkId == nil then return end
                    for _, pend in ipairs(PE.pending) do
                        if not pend.cancelled and pend.attackId == atkId then
                            pend.cancelled = true
                        end
                    end
                end

                local function scheduleFixedZone(caster, pos, hitAt, radius, label, actionType, atkId, multiHits, multiInt)
                    if caster and caster == getChar() then return end
                    if typeof(pos) ~= "Vector3" or type(hitAt) ~= "number" then return end
                    local hrp = getHRP()
                    local r = math.max(3, tonumber(radius) or 10)
                    if hrp and (Vector3.new(hrp.Position.X - pos.X, 0, hrp.Position.Z - pos.Z).Magnitude <= (r + 12)) then
                        enqueueThreat({
                            attacker = caster,
                            attackId = atkId,
                            fixedPos = pos,
                            hitAt = hitAt,
                            actionType = actionType or "Dodge",
                            source = label,
                            priority = 4,
                            hasGroundGeo = true,
                            range = r,
                            aoe = true,
                            requireFacing = false,
                            multiHits = multiHits or 1,
                            multiInterval = multiInt or 0,
                        })
                    end
                end

                local function scheduleRayLane(caster, originPos, dirVec, dist, travelSec, halfW, label, actionType, isSimultaneous)
                    if caster and caster == getChar() then return end
                    if typeof(originPos) ~= "Vector3" or typeof(dirVec) ~= "Vector3" then return end
                    local flatDir = Vector3.new(dirVec.X, 0, dirVec.Z)
                    if flatDir.Magnitude < 0.05 then return end
                    local fwd = flatDir.Unit
                    local right = Vector3.new(-fwd.Z, 0, fwd.X)
                    local hrp = getHRP()
                    if not hrp then return end
                    local rel = hrp.Position - originPos
                    if math.abs(rel.Y) > 16 then return end
                    local relFlat = Vector3.new(rel.X, 0, rel.Z)
                    local along = relFlat:Dot(fwd)
                    local side = math.abs(relFlat:Dot(right))
                    local len = math.max(4, tonumber(dist) or 20)
                    local hw = math.max(2.5, tonumber(halfW) or 5.0)
                    if along >= -2.5 and along <= (len + 3.0) and side <= (hw + 2.5) then
                        local dur = math.max(0.05, tonumber(travelSec) or 0.25)
                        local eta = isSimultaneous and dur or (dur * math.clamp(math.max(0, along) / len, 0, 1))
                        local hitClk = os.clock() + eta
                        local lane = {
                            key = label,
                            originPos = originPos,
                            fwd = fwd,
                            right = right,
                            range = len,
                            width = hw * 2,
                            offset = 0,
                            hitAtServer = Workspace:GetServerTimeNow() + eta,
                        }
                        enqueueThreat({
                            attacker = caster,
                            laneKey = label,
                            lane = lane,
                            hitAt = hitClk,
                            actionType = actionType or "Dodge",
                            source = label,
                            priority = 4,
                            hasGroundGeo = true,
                            aoe = true,
                            requireFacing = false,
                        })
                    end
                end

                local function scheduleRingWave(caster, centerPos, startClk, speed, maxR, bandHalf, label, actionType)
                    if caster and caster == getChar() then return end
                    if typeof(centerPos) ~= "Vector3" then return end
                    local hrp = getHRP()
                    if not hrp then return end
                    local spd = math.max(5, tonumber(speed) or 35)
                    local mr = math.max(6, tonumber(maxR) or 30)
                    local band = math.max(1.5, tonumber(bandHalf) or 3.0)
                    local d = Vector3.new(hrp.Position.X - centerPos.X, 0, hrp.Position.Z - centerPos.Z).Magnitude
                    if d <= (mr + band + 2.5) and math.abs(hrp.Position.Y - centerPos.Y) <= 18 then
                        local hitClk = startClk + math.max(0, (d - band) / spd)
                        if (hitClk - os.clock()) >= -0.05 and (hitClk - os.clock()) <= 4.5 then
                            enqueueThreat({
                                attacker = caster,
                                fixedPos = centerPos,
                                hitAt = hitClk,
                                actionType = actionType or "Dodge",
                                source = label,
                                priority = 4,
                                hasGroundGeo = true,
                                range = mr + band + 4,
                                aoe = true,
                                requireFacing = false,
                            })
                        end
                    end
                end

                local function installSkillAndCritHooks()
                    local fxRoot = modsRoot:FindFirstChild("Effects")
                    local skRoot = modsRoot:FindFirstChild("SkillEffects")

                    -- 1. CriticalEffects.Rifle(caster, target) — 200-stud laser lock-on
                    hookModFn(findMod(fxRoot, "CriticalEffects"), "Rifle", function(caster, target)
                        if target == getChar() and caster and caster ~= target then
                            local hrp = getHRP()
                            local aPos = getModelPosition(caster)
                            local dist = (hrp and aPos) and (hrp.Position - aPos).Magnitude or 0
                            enqueueThreat({
                                attacker = caster,
                                hitAt = os.clock() + 0.44 + math.clamp(dist / 200, 0, 0.65),
                                actionType = "Block",
                                source = "Crit:RifleLock",
                                priority = 4,
                                hasGroundGeo = true,
                                range = 200,
                                aoe = true,
                                requireFacing = false,
                            })
                        end
                    end)

                    if not skRoot then return end

                    -- 2. Sniper / Swords / Guns Lock-On & Exact Windup Hooks
                    local function hookTargetLock(modInst, fnName, exactSec, label, mHits, mInt)
                        hookModFn(modInst, fnName, function(caster, target)
                            if target == getChar() and caster and caster ~= target then
                                enqueueThreat({
                                    attacker = caster,
                                    hitAt = os.clock() + exactSec,
                                    actionType = "Block",
                                    source = label,
                                    priority = 4,
                                    hasGroundGeo = true,
                                    range = 120,
                                    aoe = true,
                                    requireFacing = false,
                                    multiHits = mHits or 1,
                                    multiInterval = mInt or 0,
                                })
                            end
                        end)
                    end

                    local duMod = findMod(skRoot, "Sniper", "Double Up")
                    hookTargetLock(duMod, "Windup2F", 0.59, "Sniper:DoubleUp2F", 1, 0)
                    hookTargetLock(duMod, "Windup2R", 0.69, "Sniper:DoubleUp2R", 2, 0.217)
                    hookTargetLock(findMod(skRoot, "Sniper", "Bomb Dial"), "Windup", 0.49, "Sniper:BombDialLock", 1, 0)
                    hookTargetLock(findMod(skRoot, "Spearwing", "Jetstream"), "Air1", 0.20, "Spearwing:JetstreamAir", 1, 0)

                    hookModFn(findMod(skRoot, "Rush", "Twin Mistral"), "Windup", function(caster, targets)
                        local myC = getChar()
                        if myC and caster and caster ~= myC and type(targets) == "table" and table.find(targets, myC) then
                            enqueueThreat({
                                attacker = caster, hitAt = os.clock() + 0.29, actionType = "Block",
                                source = "Rush:TwinMistral", priority = 4, hasGroundGeo = true,
                                range = 120, aoe = true, requireFacing = false,
                            })
                        end
                    end)

                    local function hookWindupBox(modInst, fnName, exactSec, label, rng, wid, lunge, isDash, isAoe, mHits, mInt)
                        hookModFn(modInst, fnName, function(caster)
                            if not caster or caster == getChar() then return end
                            enqueueThreat({
                                attacker = caster, hitAt = os.clock() + exactSec, actionType = "Block",
                                source = label, priority = 3, hasGroundGeo = false,
                                range = rng, width = wid, lunge = lunge, isDashMove = isDash,
                                aoe = isAoe, requireFacing = not isAoe,
                                multiHits = mHits or 1, multiInterval = mInt or 0,
                            })
                        end)
                    end

                    hookWindupBox(findMod(skRoot, "Three Sword", "Purgatory"), "Windup", 0.58, "3SS:Purgatory", 30, 12, 14, true, false, 1, 0)
                    hookWindupBox(findMod(skRoot, "Two Sword", "Paradise Waterfall"), "Windup", 0.42, "2SS:ParadiseWaterfall", 26, 9.5, 14, true, false, 1, 0)
                    hookWindupBox(findMod(skRoot, "Rush", "Still Wind"), "Windup", 0.40, "Rush:StillWind", 24, 9.5, 14, true, false, 2, 0.13)

                    -- 3. Martial Arts & Haki Hooks
                    hookModFn(findMod(skRoot, "Boxing", "Phantom Hook"), "Indicator", function(caster, targetName)
                        local myC = getChar()
                        local ents = Workspace:FindFirstChild("Entities")
                        local tgt = (ents and type(targetName) == "string") and ents:FindFirstChild(targetName) or nil
                        if myC and tgt == myC and caster and caster ~= myC then
                            enqueueThreat({
                                attacker = caster, hitAt = os.clock() + 0.34, actionType = "Block",
                                source = "Boxing:PhantomHook", priority = 4, hasGroundGeo = true,
                                range = 120, aoe = true, requireFacing = false,
                            })
                        end
                    end)
                    hookWindupBox(findMod(skRoot, "Boxing", "Gazelle Punch"), "Emitted", 0.30, "Boxing:GazelleEmitted", 20, 8, 9, true, false, 1, 0)
                    hookTargetLock(findMod(skRoot, "FishmanKarate", "Shark-Skin Palm"), "Turned", 0.18, "FK:SharkSkinTurned", 1, 0)
                    hookTargetLock(findMod(skRoot, "Muay Thai", "Wayfinder"), "Gyro", 0.30, "MuayThai:WayfinderLock", 1, 0)
                    hookWindupBox(findMod(skRoot, "Rokushiki", "Rokuogan"), "Foreshadow", 0.30, "Rokushiki:RokuoganBlast", 24, 24, 0, false, true, 1, 0)

                    local sdMod = findMod(skRoot, "Conqueror", "Spirit Domination")
                    hookModFn(sdMod, "Charge", function(caster, _, _, rangesTbl)
                        if caster and caster ~= getChar() and type(rangesTbl) == "table" then
                            PE.conqChargeRanges[caster] = rangesTbl
                            local r1 = tonumber(rangesTbl[1])
                            if r1 then PE.conqChargeRadius[caster] = r1 + 2 end
                        end
                    end, true)
                    hookModFn(sdMod, "ChargeTier", function(caster, tier)
                        if caster and caster ~= getChar() then
                            local tbl = PE.conqChargeRanges[caster]
                            local r = (tbl and tonumber(tbl[tier])) or nil
                            if r then
                                PE.conqChargeRadius[caster] = r + 2
                                for _, pend in ipairs(PE.pending) do
                                    if not pend.cancelled and pend.attacker == caster and pend.animId == "134740688999402" then
                                        pend.range = r + 2
                                        pend.width = r + 2
                                    end
                                end
                            end
                        end
                    end, true)

                    -- 4. Logia / Tremor Fruit Hooks
                    hookModFn(findMod(skRoot, "Flame", "Kagerou"), "Reappear", function(caster, _, toCF, target)
                        if caster and caster ~= getChar() and typeof(toCF) == "CFrame" then
                            local r = (target == getChar()) and 14 or 10
                            scheduleFixedZone(caster, toCF.Position, os.clock() + 0.15, r, "Flame:KagerouCounter", "Block")
                        end
                    end)
                    hookModFn(findMod(skRoot, "Flame", "Flame Emperor"), "SelfNova", function(caster, targetCF, radius)
                        if caster and caster ~= getChar() and typeof(targetCF) == "CFrame" then
                            scheduleFixedZone(caster, targetCF.Position, os.clock() + 0.18, (tonumber(radius) or 40) + 2, "Flame:SelfNova", "Dodge")
                        end
                    end)

                    local yataMod = findMod(skRoot, "Light", "Yata no Kagami")
                    hookModFn(yataMod, "CounterBlink", function(caster, _, toCF)
                        if caster and caster ~= getChar() and typeof(toCF) == "CFrame" then
                            scheduleFixedZone(caster, toCF.Position, os.clock() + 0.12, 14, "Light:YataCounterBlink", "Block")
                        end
                    end)
                    hookModFn(yataMod, "ChaseBlink", function(caster, _, toCF)
                        if caster and caster ~= getChar() and typeof(toCF) == "CFrame" then
                            scheduleFixedZone(caster, toCF.Position, os.clock() + 0.12, 14, "Light:YataChaseBlink", "Block")
                        end
                    end)
                    hookModFn(yataMod, "MirrorKickDown", function(caster, _, landVec, targets)
                        if caster and caster ~= getChar() then
                            local myC = getChar()
                            if typeof(landVec) == "Vector3" then
                                scheduleFixedZone(caster, landVec, os.clock() + 0.10, 10, "Light:YataKickDown", "Block")
                            elseif myC and type(targets) == "table" and table.find(targets, myC) then
                                enqueueThreat({
                                    attacker = caster, hitAt = os.clock() + 0.10, actionType = "Block",
                                    source = "Light:YataKickDown", priority = 4, hasGroundGeo = true,
                                    range = 24, aoe = true, requireFacing = false,
                                })
                            end
                        end
                    end)

                    local lpMod = findMod(skRoot, "Light", "Light Prison")
                    hookModFn(lpMod, "Hit", function(caster, centerCF)
                        if caster and caster ~= getChar() and typeof(centerCF) == "CFrame" then
                            scheduleFixedZone(caster, centerCF.Position, os.clock() + 0.40, 19, "Light:PrisonCollapse", "Dodge")
                        end
                    end)
                    hookModFn(lpMod, "MiniHit", function(caster, targetList)
                        local myC = getChar()
                        if myC and caster and caster ~= myC and type(targetList) == "table" and table.find(targetList, myC) then
                            enqueueThreat({
                                attacker = caster, hitAt = os.clock() + 0.40, actionType = "Dodge",
                                source = "Light:MiniPrison", priority = 4, hasGroundGeo = true,
                                range = 20, aoe = true, requireFacing = false,
                            })
                        end
                    end)

                    hookModFn(findMod(skRoot, "Light", "Light Crescent"), "Release", function(caster, originVec, dirVec, dist, speed, width)
                        if caster and caster ~= getChar() and typeof(originVec) == "Vector3" and typeof(dirVec) == "Vector3" then
                            local d = tonumber(dist) or 48
                            local spd = math.max(20, tonumber(speed) or 140)
                            scheduleRayLane(caster, originVec, dirVec, d, d / spd, (tonumber(width) or 12) * 0.5, "Light:Crescent", "Block")
                        end
                    end)
                    hookModFn(findMod(skRoot, "Light", "Sacred Mirror"), "ShootDown", function(caster, targetPos)
                        if caster and caster ~= getChar() and typeof(targetPos) == "Vector3" then
                            scheduleFixedZone(caster, targetPos, os.clock() + 0.25, 11, "Light:SacredMirrorDive", "Block")
                        end
                    end)

                    -- 5. Paramecia, Zoan/Wolf & Races Hooks
                    local WOLF_MOVES = {
                        FangLunge      = { est = 0.26, rng = 22, wid = 8.5, lunge = 16, dash = true,  aoe = false, hits = 1, int = 0 },
                        Pounce         = { est = 0.30, rng = 22, wid = 10,  lunge = 16, dash = true,  aoe = true,  hits = 1, int = 0 },
                        Buck           = { est = 0.28, rng = 16, wid = 10,  lunge = 10, dash = true,  aoe = true,  hits = 1, int = 0 },
                        M4             = { est = 0.28, rng = 12, wid = 9.0, lunge = 4,  dash = false, aoe = true,  hits = 1, int = 0 },
                        Hamstring      = { est = 0.26, rng = 15, wid = 8.5, lunge = 10, dash = true,  aoe = false, hits = 1, int = 0 },
                        MoonfangFrenzy = { est = 0.24, rng = 18, wid = 9.5, lunge = 12, dash = true,  aoe = false, hits = 5, int = 0.18 },
                    }
                    hookModFn(findMod(skRoot, "Wolf", "Beast Strike"), "Begin", function(caster, moveName)
                        if not caster or caster == getChar() then return end
                        local spec = WOLF_MOVES[tostring(moveName or "")] or WOLF_MOVES.M4
                        enqueueThreat({
                            attacker = caster, hitAt = os.clock() + spec.est, actionType = "Block",
                            source = "Wolf:" .. tostring(moveName or "Strike"), priority = 3,
                            hasGroundGeo = false, range = spec.rng, width = spec.wid, lunge = spec.lunge,
                            isDashMove = spec.dash, aoe = spec.aoe, requireFacing = not spec.aoe,
                            multiHits = spec.hits, multiInterval = spec.int,
                        })
                    end)
                    hookModFn(findMod(skRoot, "Wolf", "Pack Howl"), "Howl", function(caster, radius)
                        if not caster or caster == getChar() then return end
                        local r = (tonumber(radius) or 17) + 2
                        enqueueThreat({
                            attacker = caster, hitAt = os.clock() + 0.14, actionType = "Block",
                            source = "Wolf:PackHowl", priority = 3, hasGroundGeo = true,
                            range = r, aoe = true, requireFacing = false,
                        })
                    end)
                    hookModFn(findMod(skRoot, "String", "StringVfx"), "Cage", function(caster, _, centre)
                        if caster and caster ~= getChar() and typeof(centre) == "Vector3" then
                            scheduleFixedZone(caster, centre, os.clock() + 0.35, 21, "String:Birdcage", "Block", nil, 7, 0.30)
                        end
                    end)
                    hookModFn(findMod(skRoot, "Barrier", "BarrierVfx"), "Drive", function(caster, _, goalCF, dur)
                        if caster and caster ~= getChar() and typeof(goalCF) == "CFrame" then
                            local aPos = getModelPosition(caster)
                            if aPos then
                                local delta = goalCF.Position - aPos
                                scheduleRayLane(caster, aPos, delta, math.max(12, delta.Magnitude), tonumber(dur) or 0.42, 6.5, "Barrier:WallDrive", "Dodge")
                            end
                        end
                    end)
                    hookModFn(findMod(skRoot, "Bomb", "BombVfx"), "Glow", function(caster, duration)
                        if caster and caster ~= getChar() then
                            PE.bombBodyGlowUntil[caster] = os.clock() + (tonumber(duration) or 1.2)
                        end
                    end, true)
                    hookModFn(findMod(skRoot, "Mink", "Bristle"), "Stance", function(caster, duration)
                        if caster and caster ~= getChar() then
                            PE.bristleStanceUntil[caster] = os.clock() + (tonumber(duration) or 1.0) + 0.1
                        end
                    end, true)
                end

                local function installMobAndBossHooks()
                    local mobFx = modsRoot:FindFirstChild("MobEffects")
                    local mobSk = modsRoot:FindFirstChild("SkillEffects") and modsRoot.SkillEffects:FindFirstChild("MobSkills")

                    -- 6. East Blue Bosses (ClockTowerBomber, ClockTowerParasol, Usurper)
                    if mobFx then
                        local ftMod = findMod(mobFx, "ClockTowerBomber", "Fuse Toss")
                        hookModFn(ftMod, "Bomb", function(caster, bombPart, landPos, fuseSec, blastR)
                            if typeof(landPos) == "Vector3" then
                                scheduleFixedZone(caster, landPos, os.clock() + (tonumber(fuseSec) or 1.2), (tonumber(blastR) or 10) + 2.5, "Bomber:FuseToss", "Dodge", bombPart)
                            end
                        end)
                        hookModFn(ftMod, "Kick", function(_, bombPart) cancelByAttackId(bombPart) end, true)
                        hookModFn(ftMod, "Pop", function(_, bombPart) cancelByAttackId(bombPart) end, true)

                        local lulMod = findMod(mobFx, "ClockTowerParasol", "Lullaby")
                        hookModFn(lulMod, "Hum", function(caster, windupSec, _, radius)
                            if not caster or caster == getChar() then return end
                            enqueueThreat({
                                attacker = caster, attackId = "Lullaby_" .. caster.Name,
                                hitAt = os.clock() + (tonumber(windupSec) or 0.8), actionType = "Dodge",
                                source = "Parasol:Lullaby", priority = 4, hasGroundGeo = true,
                                range = (tonumber(radius) or 14) + 2.5, aoe = true, requireFacing = false,
                            })
                        end)
                        hookModFn(lulMod, "Hush", function(caster)
                            if caster then cancelByAttackId("Lullaby_" .. caster.Name) end
                        end, true)

                        local pcMod = findMod(mobFx, "ClockTowerParasol", "Parasol Cut")
                        hookModFn(pcMod, "Point", function(caster, windupSec)
                            if not caster or caster == getChar() then return end
                            enqueueThreat({
                                attacker = caster, hitAt = os.clock() + (tonumber(windupSec) or 0.45),
                                actionType = "Block", source = "Parasol:CutPoint", priority = 3,
                                hasGroundGeo = false, range = 24, width = 8.5, lunge = 14, isDashMove = true, aoe = false,
                            })
                        end)
                        hookModFn(pcMod, "Dash", function(caster, originCF, dist, dashSec)
                            if typeof(originCF) == "CFrame" then
                                scheduleRayLane(caster, originCF.Position, originCF.LookVector, tonumber(dist) or 22, tonumber(dashSec) or 0.30, 4.5, "Parasol:CutDash", "Block")
                            end
                        end)
                        hookModFn(pcMod, "Spin", function(caster, centerCF, radius)
                            if typeof(centerCF) == "CFrame" then
                                scheduleFixedZone(caster, centerCF.Position, os.clock() + 0.12, (tonumber(radius) or 12) + 2, "Parasol:CutSpin", "Block")
                            end
                        end)

                        local pfMod = findMod(mobFx, "Usurper", "Powder Feint")
                        hookModFn(pfMod, "Smoke", function(caster)
                            if not caster then return end
                            for _, pend in ipairs(PE.pending) do
                                if not pend.cancelled and pend.attacker == caster and pend.animId == "91304692520877" then
                                    pend.cancelled = true
                                end
                            end
                        end, true)
                        hookModFn(pfMod, "Lunge", function(caster)
                            if not caster or caster == getChar() then return end
                            enqueueThreat({
                                attacker = caster, hitAt = os.clock() + 0.25, actionType = "Block",
                                source = "Usurper:PowderLunge", priority = 4, hasGroundGeo = false,
                                range = 14, width = 8.5, lunge = 8, isDashMove = true, aoe = false,
                            })
                        end)

                        -- 7. Grand Line Bosses: Crocodile, Smoker, Hassan, Dren, Priest Harrow, Priest Velis
                        hookModFn(findMod(mobFx, "Crocodile", "Sables Pesado"), "Throw", function(caster, _, _, endPos, travelSec, scale)
                            if typeof(endPos) == "Vector3" then
                                local t = math.clamp(tonumber(travelSec) or 0.15, 0.05, 2.0)
                                scheduleFixedZone(caster, endPos, os.clock() + t, 22 * (tonumber(scale) or 1), "Croc:SablesPesado", "Dodge")
                            end
                        end)
                        local lhMod = findMod(mobFx, "Crocodile", "Lair Hazards")
                        hookModFn(lhMod, "Warn", function(caster, shape, cf, rngOrRad, warnSec, laneW)
                            if typeof(cf) ~= "CFrame" then return end
                            local wSec = tonumber(warnSec) or 0.8
                            if shape == "Lane" then
                                scheduleRayLane(caster, cf.Position, cf.LookVector, tonumber(rngOrRad) or 28, wSec, (tonumber(laneW) or 6) * 0.5, "Croc:LairLane", "Dodge", true)
                            else
                                scheduleFixedZone(caster, cf.Position, os.clock() + wSec, (tonumber(rngOrRad) or 10) + 2.5, "Croc:LairCircle", "Dodge")
                            end
                        end)
                        hookModFn(lhMod, "Fall", function(caster, targetCF, radius, fallSec)
                            if typeof(targetCF) == "CFrame" then
                                scheduleFixedZone(caster, targetCF.Position, os.clock() + (tonumber(fallSec) or 0.6), (tonumber(radius) or 5) + 2.5, "Croc:LairFall", "Dodge")
                            end
                        end)
                        hookModFn(lhMod, "Shock", function(caster, originCF, warnSec, speed, maxR)
                            if typeof(originCF) == "CFrame" then
                                scheduleRingWave(caster, originCF.Position, os.clock() + (tonumber(warnSec) or 0.5), speed, maxR, 3.0, "Croc:LairShock", "Dodge")
                            end
                        end)

                        -- Smoker (8 combat modules)
                        hookModFn(findMod(mobFx, "Smoker", "Jitte Barrage"), "Windup", function(caster, dur)
                            if not caster or caster == getChar() then return end
                            enqueueThreat({
                                attacker = caster, hitAt = os.clock() + (tonumber(dur) or 0.4), actionType = "Block",
                                source = "Smoker:JitteBarrage", priority = 3, hasGroundGeo = false,
                                range = 13, width = 8.5, lunge = 4, aoe = false, multiHits = 4, multiInterval = 0.18,
                            })
                        end)
                        local jpMod = findMod(mobFx, "Smoker", "Jitte Pin")
                        hookModFn(jpMod, "Crouch", function(caster, dur)
                            if not caster or caster == getChar() then return end
                            enqueueThreat({
                                attacker = caster, hitAt = os.clock() + (tonumber(dur) or 0.4) + 0.07, actionType = "Dodge",
                                source = "Smoker:JittePin", priority = 3, hasGroundGeo = false,
                                range = 22, width = 8, lunge = 14, isDashMove = true, aoe = false,
                            })
                        end)
                        hookModFn(jpMod, "Thrust", function(caster, originCF, dist)
                            if typeof(originCF) == "CFrame" then
                                scheduleRayLane(caster, originCF.Position, originCF.LookVector, tonumber(dist) or 20, 0.14, 4.0, "Smoker:JitteThrust", "Dodge")
                            end
                        end)
                        hookModFn(findMod(mobFx, "Smoker", "White Blow"), "Fist", function(caster, originCF, dist, travelSec)
                            if typeof(originCF) == "CFrame" then
                                scheduleRayLane(caster, originCF.Position, originCF.LookVector, tonumber(dist) or 26, tonumber(travelSec) or 0.25, 5.0, "Smoker:WhiteBlow", "Dodge")
                            end
                        end)
                        hookModFn(findMod(mobFx, "Smoker", "White Chase"), "Launch", function(caster, _, endPos, travelSec)
                            if typeof(endPos) == "Vector3" then
                                scheduleFixedZone(caster, endPos, os.clock() + (tonumber(travelSec) or 0.25) + 0.08, 14, "Smoker:WhiteChase", "Block", nil, 2, 0.26)
                            end
                        end)
                        hookModFn(findMod(mobFx, "Smoker", "White Fade"), "Mark", function(caster, target, targetPos, countdownSec)
                            if not caster or caster == getChar() then return end
                            local act = (caster:GetAttribute("TelegraphKind") and classifyTelegraphKind(caster:GetAttribute("TelegraphKind"))) or "Block"
                            local hitClk = os.clock() + (tonumber(countdownSec) or 0.55)
                            if target == getChar() then
                                enqueueThreat({
                                    attacker = caster, hitAt = hitClk, actionType = act,
                                    source = "Smoker:WhiteFade", priority = 4, hasGroundGeo = true,
                                    range = 120, aoe = true, requireFacing = false,
                                })
                            elseif typeof(targetPos) == "Vector3" then
                                scheduleFixedZone(caster, targetPos, hitClk, 11, "Smoker:WhiteFade", act)
                            end
                        end)
                        hookModFn(findMod(mobFx, "Smoker", "White Launcher"), "Leg", function(caster, _, endPos, travelSec)
                            if typeof(endPos) == "Vector3" then
                                scheduleFixedZone(caster, endPos, os.clock() + (tonumber(travelSec) or 0.3), 12, "Smoker:WhiteLauncher", "Block")
                            end
                        end)
                        hookModFn(findMod(mobFx, "Smoker", "White Press"), "Cloud", function(caster, topPos, hangSec)
                            if typeof(topPos) == "Vector3" then
                                scheduleFixedZone(caster, topPos, os.clock() + (tonumber(hangSec) or 0.6), 20, "Smoker:WhitePress", "Dodge")
                            end
                        end)
                        hookModFn(findMod(mobFx, "Smoker", "White Snake"), "Mark", function(caster, framesTbl, radius, delaySec)
                            if type(framesTbl) ~= "table" then return end
                            local hitClk = os.clock() + (tonumber(delaySec) or 0.5)
                            local r = (tonumber(radius) or 6) + 2.5
                            for _, cf in ipairs(framesTbl) do
                                if typeof(cf) == "CFrame" then
                                    scheduleFixedZone(caster, cf.Position, hitClk, r, "Smoker:WhiteSnake", "Dodge")
                                end
                            end
                        end)

                        -- Hassan (4 modules)
                        hookModFn(findMod(mobFx, "Hassan", "Caravan Chain"), "Throw", function(caster, originCF, rng, travelSec)
                            if typeof(originCF) == "CFrame" then
                                scheduleRayLane(caster, originCF.Position, originCF.LookVector, tonumber(rng) or 28, tonumber(travelSec) or 0.3, 4.5, "Hassan:CaravanChain", "Dodge")
                            end
                        end)
                        hookModFn(findMod(mobFx, "Hassan", "Dune Charge"), "Run", function(caster, originCF, rng, runDur, width)
                            if typeof(originCF) == "CFrame" then
                                local act = (caster and caster:GetAttribute("TelegraphKind") and classifyTelegraphKind(caster:GetAttribute("TelegraphKind"))) or "Block"
                                scheduleRayLane(caster, originCF.Position, originCF.LookVector, tonumber(rng) or 28, tonumber(runDur) or 0.4, (tonumber(width) or 10) * 0.5, "Hassan:DuneCharge", act)
                            end
                        end)
                        hookModFn(findMod(mobFx, "Hassan", "Horn of the Dunes"), "Raise", function(caster, dur)
                            if not caster or caster == getChar() then return end
                            enqueueThreat({
                                attacker = caster, hitAt = os.clock() + (tonumber(dur) or 0.5), actionType = "Block",
                                source = "Hassan:HornDunes", priority = 3, hasGroundGeo = false,
                                range = 24, aoe = true, requireFacing = false,
                            })
                        end)
                        hookModFn(findMod(mobFx, "Hassan", "Scimitar Fan"), "Raise", function(caster, dur)
                            if not caster or caster == getChar() then return end
                            enqueueThreat({
                                attacker = caster, hitAt = os.clock() + (tonumber(dur) or 0.45), actionType = "Block",
                                source = "Hassan:ScimitarFan", priority = 3, hasGroundGeo = false,
                                range = 18, width = 14, lunge = 4, aoe = false, multiHits = 3, multiInterval = 0.28,
                            })
                        end)

                        -- Sonnar (Skypiea Cloud God Boss — 4 modules)
                        hookModFn(findMod(mobFx, "Sonnar", "Six Bells Judgment"), "Lock", function(caster, pos, radius)
                            if typeof(pos) == "Vector3" then
                                scheduleFixedZone(caster, pos, os.clock() + 0.55, (tonumber(radius) or 10) + 2.5, "Sonnar:SixBellsLock", "Dodge")
                            end
                        end)
                        hookModFn(findMod(mobFx, "Sonnar", "Final Toll"), "Drop", function(caster, pos, radius)
                            if typeof(pos) == "Vector3" then
                                scheduleFixedZone(caster, pos, os.clock() + 0.35, (tonumber(radius) or 18) + 3.0, "Sonnar:FinalTollDrop", "Dodge")
                            end
                        end)
                        hookModFn(findMod(mobFx, "Sonnar", "Flash Step"), "Arrive", function(caster, pos, radius)
                            if typeof(pos) == "Vector3" then
                                scheduleFixedZone(caster, pos, os.clock() + 0.14, (tonumber(radius) or 10) + 4.0, "Sonnar:FlashStepJab", "Block")
                            end
                        end)
                        hookModFn(findMod(mobFx, "Sonnar", "Bell Toll"), "Cast", function(caster, cf)
                            if typeof(cf) == "CFrame" then
                                scheduleFixedZone(caster, cf.Position, os.clock() + 0.42, 34, "Sonnar:BellTollCast", "Block")
                            end
                        end)

                        -- Dren (2 modules)
                        hookModFn(findMod(mobFx, "Dren", "Executioner's Line"), "Raise", function(caster, dur)
                            if not caster or caster == getChar() then return end
                            enqueueThreat({
                                attacker = caster, hitAt = os.clock() + (tonumber(dur) or 0.6), actionType = "Block",
                                source = "Dren:ExecLine", priority = 3, hasGroundGeo = false,
                                range = 28, width = 8, lunge = 4, aoe = false,
                            })
                        end)
                        hookModFn(findMod(mobFx, "Dren", "DrenSand"), "SlideWarn", function(caster, cf, angle, arcDeg, innerR, outerR, warnSec)
                            if typeof(cf) ~= "CFrame" then return end
                            local hrp = getHRP()
                            if not hrp then return end
                            local rel = Vector3.new(hrp.Position.X - cf.Position.X, 0, hrp.Position.Z - cf.Position.Z)
                            local d = rel.Magnitude
                            local inR = math.max(0, (tonumber(innerR) or 0) - 2.5)
                            local outR = (tonumber(outerR) or 28) + 2.5
                            if d >= inR and d <= outR and math.abs(hrp.Position.Y - cf.Position.Y) <= 16 then
                                local ang = tonumber(angle) or 0
                                local fwd = Vector3.new(math.cos(ang), 0, math.sin(ang))
                                local dot = (d > 0.1 and fwd.Magnitude > 0.05) and rel.Unit:Dot(fwd.Unit) or 1
                                local halfArc = math.rad(math.clamp((tonumber(arcDeg) or 90) * 0.5 + 10, 15, 180))
                                if dot >= math.cos(halfArc) then
                                    scheduleFixedZone(caster, cf.Position, os.clock() + (tonumber(warnSec) or 0.7), outR, "Dren:SandSlide", "Dodge")
                                end
                            end
                        end)

                        -- Priest Harrow (3 modules)
                        hookModFn(findMod(mobFx, "Priest Harrow", "Harrow Cloud Dash"), "Dash", function(caster, fromCF, toCF, dashDur)
                            if typeof(fromCF) == "CFrame" and typeof(toCF) == "CFrame" then
                                local delta = toCF.Position - fromCF.Position
                                scheduleRayLane(caster, fromCF.Position, delta, math.max(10, delta.Magnitude), tonumber(dashDur) or 0.35, 5.5, "Harrow:CloudDash", "Block")
                            end
                        end)
                        hookModFn(findMod(mobFx, "Priest Harrow", "Harrow Downburst"), "Rise", function(caster, cf, rad, riseDur)
                            if typeof(cf) == "CFrame" then
                                scheduleFixedZone(caster, cf.Position, os.clock() + (tonumber(riseDur) or 0.55), (tonumber(rad) or 16) + 2, "Harrow:Downburst", "Block")
                            end
                        end)
                        hookModFn(findMod(mobFx, "Priest Harrow", "Harrow Gale Pull"), "Spread", function(caster, cf, rad, pullDur)
                            if typeof(cf) == "CFrame" then
                                scheduleFixedZone(caster, cf.Position, os.clock() + (tonumber(pullDur) or 0.6), (tonumber(rad) or 16) + 2, "Harrow:GalePull", "Block")
                            end
                        end)

                        -- Priest Velis (4 modules — Bell Choir & Hand Bell lack GroundTelegraphShape!)
                        hookModFn(findMod(mobFx, "Priest Velis", "Velis Bell Choir"), "Marks", function(caster, framesTbl, radius, firstHitSrv, intervalSec)
                            if type(framesTbl) ~= "table" then return end
                            local r = (tonumber(radius) or 8) + 2.5
                            local baseSrv = tonumber(firstHitSrv) or (Workspace:GetServerTimeNow() + 0.8)
                            local step = tonumber(intervalSec) or 0.25
                            for i, cf in ipairs(framesTbl) do
                                if typeof(cf) == "CFrame" then
                                    local hitClk = serverToClock(baseSrv + (i - 1) * step)
                                    if hitClk then
                                        scheduleFixedZone(caster, cf.Position, hitClk, r, "Velis:BellChoir", "Dodge")
                                    end
                                end
                            end
                        end)
                        hookModFn(findMod(mobFx, "Priest Velis", "Velis Hand Bell"), "Ring", function(caster, originCF, startSrv, speed, maxR, bandHalf)
                            if typeof(originCF) == "CFrame" then
                                local startClk = serverToClock(startSrv) or os.clock()
                                scheduleRingWave(caster, originCF.Position, startClk, speed, maxR, bandHalf, "Velis:HandBell", "Dodge")
                            end
                        end)
                        hookModFn(findMod(mobFx, "Priest Velis", "Velis Toll Mark"), "Mark", function(caster, targetCF, radius, hitSrv)
                            if typeof(targetCF) == "CFrame" then
                                local hitClk = serverToClock(hitSrv) or (os.clock() + 0.7)
                                local act = (caster and caster:GetAttribute("TelegraphKind") == "Parryable") and "Block" or "Dodge"
                                scheduleFixedZone(caster, targetCF.Position, hitClk, (tonumber(radius) or 9) + 2.5, "Velis:TollMark", act)
                            end
                        end)
                        hookModFn(findMod(mobFx, "Priest Velis", "Velis Hush"), "Windup", function(caster)
                            if not caster or caster == getChar() then return end
                            enqueueThreat({
                                attacker = caster, hitAt = os.clock() + 0.35, actionType = "Block",
                                source = "Velis:Hush", priority = 3, hasGroundGeo = false,
                                range = 11, aoe = true, requireFacing = false,
                            })
                        end)
                    end

                    -- 8. Creature MobSkills Hooks (LizardTailSlam.Wave, VenomSpit.Landing)
                    if mobSk then
                        hookModFn(findMod(mobSk, "LizardTailSlam"), "Wave", function(caster, originPos, speed, maxR, bandW, startSrv)
                            if typeof(originPos) == "Vector3" then
                                local startClk = serverToClock(startSrv) or os.clock()
                                scheduleRingWave(caster, originPos, startClk, speed, maxR, bandW or 3.0, "Mob:LizardWave", "Block")
                            end
                        end)
                        hookModFn(findMod(mobSk, "VenomSpit"), "Landing", function(caster, targetPos, hitSrv, radius)
                            if typeof(targetPos) == "Vector3" then
                                local hitClk = serverToClock(hitSrv) or (os.clock() + 0.5)
                                scheduleFixedZone(caster, targetPos, hitClk, (tonumber(radius) or 6) + 2.5, "Mob:VenomLanding", "Dodge")
                            end
                        end)
                    end
                end

                pcall(installSkillAndCritHooks)
                pcall(installMobAndBossHooks)
                if #hooked > 0 then S.hookedSkillFx = hooked end
            end
            installExtraEffectHooks()

            local entFolder = Workspace:FindFirstChild("Entities")
            if entFolder then
                for _, child in ipairs(entFolder:GetChildren()) do watchEntityForParry(child) end
                addConn(entFolder.ChildAdded:Connect(function(child)
                    if S.live and not S.unloading then watchEntityForParry(child) end
                end))
            end

            -- Layer 4: ParryTrainer Remote Listener
            local ptRemote = Remotes:FindFirstChild("ParryTrainer")
            if ptRemote and ptRemote:IsA("RemoteEvent") then
                addConn(ptRemote.OnClientEvent:Connect(function(kind, payload)
                    if not S.live or S.unloading or not S.parry.autoParry then return end
                    if kind == "Threat" and type(payload) == "table" then
                        local hitAt = serverToClock(payload.ImpactAt)
                            or (payload.PressFrom and (serverToClock(payload.PressFrom) + ((S.parry.leadMs or 65) / 1000)))
                            or (os.clock() + 0.10)
                        enqueueThreat({
                            attacker = nil,
                            hitAt = hitAt,
                            actionType = (payload.Parryable == false) and "Dodge" or "Block",
                            source = "ParryTrainer",
                            priority = 4,
                            hasGroundGeo = true,
                            aoe = true,
                            requireFacing = false,
                        })
                    end
                end))
            end

            -- Layer 5: MainClient.QTE Hook
            local function hookQTEModule(char)
                if not char or not S.live or S.unloading then return end
                local mc = char:WaitForChild("MainClient", 10)
                local qteMod = mc and mc:WaitForChild("QTE", 10)
                if not qteMod then return end
                local okQ, QTE = pcall(require, qteMod)
                if not okQ or type(QTE) ~= "table" or S.hookedQTE[QTE] then return end
                local origInd, origNew = QTE.indicator, QTE.new
                S.hookedQTE[QTE] = { indicator = origInd, new = origNew }

                QTE.indicator = function(duration, serverTime, label, action, ...)
                    local obj = origInd(duration, serverTime, label, action, ...)
                    if S.live and not S.unloading and S.parry.autoParry then
                        local act = (type(action) == "string" and (action == "Dash" or action == "Dodge")) and "Dodge" or "Block"
                        local lifetime = (type(duration) == "number" and type(serverTime) == "number")
                            and (duration - (Workspace:GetServerTimeNow() - serverTime)) or 0.25
                        local delaySec = math.clamp(math.min(lifetime * 0.2, (S.parry.reactionDelayMs or 35) / 1000), 0, 0.25)
                        enqueueThreat({
                            attacker = nil,
                            hitAt = os.clock() + delaySec + ((S.parry.leadMs or 65) / 1000),
                            actionType = act,
                            source = "QTE:" .. tostring(label or "Parry"),
                            priority = 4,
                            hasGroundGeo = true,
                            aoe = true,
                            requireFacing = false,
                        })
                    end
                    return obj
                end

                QTE.new = function(name, duration, serverTime, seqStr, ...)
                    local obj = origNew(name, duration, serverTime, seqStr, ...)
                    if obj and S.live and not S.unloading and S.parry.autoQTE then
                        task.spawn(function()
                            task.wait(0.06)
                            if not S.live or S.unloading or not S.parry.autoQTE or obj.Destroyed then return end
                            if type(obj.Sequence) == "table" and type(obj.PressSequence) == "function" then
                                for _, k in ipairs(obj.Sequence) do
                                    if obj.Destroyed or not S.parry.autoQTE then break end
                                    pcall(obj.PressSequence, obj, k)
                                    task.wait(0.07)
                                end
                                S.parry.qteCount = S.parry.qteCount + 1
                            elseif type(obj.Fire) == "function" then
                                pcall(obj.Fire, obj)
                                S.parry.qteCount = S.parry.qteCount + 1
                            end
                        end)
                    end
                    return obj
                end
            end

            if LocalPlayer.Character then task.spawn(hookQTEModule, LocalPlayer.Character) end
            addConn(LocalPlayer.CharacterAdded:Connect(function(char)
                if S.live and not S.unloading then task.spawn(hookQTEModule, char) end
            end))
        end
        installHooks()

        -- ====================================================================
        -- 6. LIVE PROJECTILE TRACKER (All 46 Projectiles: 3-Axis Box, Raycast, Ground Impact, Explosions, CurvePath, Bezier, Homing, DelayStep!)
        -- ====================================================================
        local function getProjMapRayParams()
            local params = RaycastParams.new()
            params.FilterType = Enum.RaycastFilterType.Exclude
            local excl = {}
            local entF = Workspace:FindFirstChild("Entities")
            local fxF = Workspace:FindFirstChild("Effects")
            local myC = getChar()
            if entF then table.insert(excl, entF) end
            if fxF then table.insert(excl, fxF) end
            if myC then table.insert(excl, myC) end
            params.FilterDescendantsInstances = excl
            return params
        end

        local function predictProjIntercept(proj, pPos, myPos, now)
            local remLife = math.max(0.02, proj.expiresAt - now)
            local elapsed = math.max(0, now - proj.startedAt)

            -- 0. Dynamic 3-axis dimensions (+ optional IncreaseProperties growth)
            local effW = proj.halfW or proj.radius or 3.5
            local effH = proj.halfH or proj.radius or 3.5
            local effL = proj.halfL or proj.radius or 3.5
            if proj.incProps then
                local rInc = tonumber(proj.incProps.Radius)
                if rInc then
                    effW = math.clamp(effW + rInc * elapsed, 1, 35)
                    effH = math.clamp(effH + rInc * elapsed, 1, 35)
                    effL = math.clamp(effL + rInc * elapsed, 1, 35)
                else
                    if tonumber(proj.incProps.Width) then effW = math.clamp(effW + tonumber(proj.incProps.Width) * 0.5 * elapsed, 1, 35) end
                    if tonumber(proj.incProps.Height) then effH = math.clamp(effH + tonumber(proj.incProps.Height) * 0.5 * elapsed, 1, 35) end
                    if tonumber(proj.incProps.Range) then effL = math.clamp(effL + tonumber(proj.incProps.Range) * 0.5 * elapsed, 1, 35) end
                end
            end
            local latPad = proj.isRaycast and 1.2 or 2.2
            local hitR = math.max(effW, effL) + latPad

            -- DelayStep: projectile hovers at ~0.1 velocity until delayStep expires (e.g. Divine Rain)!
            local delayWait = 0
            if proj.delayStep and proj.delayStep > 0 and elapsed < proj.delayStep then
                delayWait = proj.delayStep - elapsed
            end

            -- 1. Fireflies CurvePath (vel=0.01; driven by CurveTravelTime + CurveLanding / AutoTrackedTarget!)
            if proj.name == "Fireflies" and proj.curveTravel then
                local eta = math.max(0, (proj.startedAt + proj.curveTravel) - now)
                local targetPos = proj.homingUs and myPos or proj.curveLanding
                local bR = proj.burstR or 5.0
                if targetPos and (myPos - targetPos).Magnitude <= (bR + 2.5) then
                    local away = Vector3.new(myPos.X - targetPos.X, 0, myPos.Z - targetPos.Z)
                    local evDir = (away.Magnitude > 0.05) and away.Unit or Vector3.new(0, 0, 1)
                    return true, eta, evDir, bR + 5.0
                end
                if elapsed >= (proj.curveArm or 0.25) and (myPos - pPos).Magnitude <= (bR + 2.5) then
                    local away = Vector3.new(myPos.X - pPos.X, 0, myPos.Z - pPos.Z)
                    return true, 0.06, (away.Magnitude > 0.05) and away.Unit or Vector3.new(0, 0, 1), bR + 4.5
                end
                return false, nil, nil, 0
            end

            -- 2. Exact Bezier Curve Path (e.g. Charged 1SS:Flying Dragon Blaze!)
            if proj.bezier and type(proj.bezier.CalculatePositionRelativeToLength) == "function" then
                local life = math.max(0.08, proj.totalLife or 0.6)
                local steps = 16
                local dt = remLife / steps
                local prev = pPos
                local bestEta, bestDir, bestExit = nil, nil, 0
                for s = 1, steps do
                    local tFuture = elapsed + s * dt
                    local alpha = math.clamp(tFuture / life, 0, 1)
                    local okB, nxt = pcall(proj.bezier.CalculatePositionRelativeToLength, proj.bezier, alpha)
                    if okB and typeof(nxt) == "Vector3" then
                        local seg = nxt - prev
                        local segLen = seg.Magnitude
                        local effR = (s == steps) and math.max(hitR + 6.0, (proj.burstR or 11.0) + 2.2) or hitR
                        if segLen > 0.01 then
                            local segDir = seg / segLen
                            local projT = math.clamp((myPos - prev):Dot(segDir), 0, segLen)
                            local closest = prev + segDir * projT
                            if (myPos - closest).Magnitude <= effR then
                                bestEta = math.max(0, (s - 1) * dt + (projT / segLen) * dt)
                                local flatDir = Vector3.new(segDir.X, 0, segDir.Z)
                                flatDir = (flatDir.Magnitude > 0.05) and flatDir.Unit or Vector3.new(0, 0, 1)
                                local right = Vector3.new(-flatDir.Z, 0, flatDir.X)
                                local sideSign = ((myPos - closest):Dot(right) >= 0) and 1 or -1
                                bestDir = (right * sideSign).Unit
                                bestExit = effR + 5.0
                                break
                            end
                        elseif (myPos - nxt).Magnitude <= effR then
                            bestEta = math.max(0, s * dt)
                            local away = Vector3.new(myPos.X - nxt.X, 0, myPos.Z - nxt.Z)
                            bestDir = (away.Magnitude > 0.05) and away.Unit or Vector3.new(0, 0, 1)
                            bestExit = effR + 5.0
                            break
                        end
                        prev = nxt
                    end
                end
                if bestEta then
                    return true, bestEta + delayWait, bestDir, bestExit
                end
                return false, nil, nil, 0
            end

            -- 3. AutoTrackedTarget Homing Projectile (aimed straight at LocalPlayer!)
            if proj.homingUs then
                local toMe = myPos - pPos
                local d = toMe.Magnitude
                local spd = math.max(15, proj.liveSpd or proj.vel)
                if d <= (spd * remLife + hitR + 4.0) then
                    local eta = math.max(0, (d - effL) / spd) + delayWait
                    local flatDir = Vector3.new(toMe.X, 0, toMe.Z)
                    flatDir = (flatDir.Magnitude > 0.05) and flatDir.Unit or Vector3.new(0, 0, 1)
                    local right = Vector3.new(-flatDir.Z, 0, flatDir.X)
                    return true, eta, right, hitR + 5.0
                end
                return false, nil, nil, 0
            end

            local grav = proj.gravity or 0
            -- 4. Parabolic Gravity + Ground-Raycast Termination (DoubleUpBomb, Cannonball, Water Spit!)
            if math.abs(grav) > 5 then
                local vVec = proj.liveVelVec or (proj.dir * proj.vel)
                local horizon = math.min(remLife, 1.25)
                local steps = 14
                local dt = horizon / steps
                local prev = pPos
                local rayParams = proj.burstR and getProjMapRayParams() or nil
                for s = 1, steps do
                    local t = s * dt
                    local nxt = pPos + vVec * t + Vector3.new(0, 0.5 * grav * t * t, 0)
                    local seg = nxt - prev
                    local segLen = seg.Magnitude
                    if segLen > 0.01 then
                        local groundHit = rayParams and Workspace:Raycast(prev, seg, rayParams) or nil
                        if groundHit then
                            local hitFrac = math.clamp((groundHit.Position - prev).Magnitude / segLen, 0, 1)
                            local impactEta = math.max(0, (s - 1) * dt + hitFrac * dt) + delayWait
                            local bR = proj.burstR + 2.2
                            if (myPos - groundHit.Position).Magnitude <= bR then
                                local away = Vector3.new(myPos.X - groundHit.Position.X, 0, myPos.Z - groundHit.Position.Z)
                                return true, impactEta, (away.Magnitude > 0.05) and away.Unit or Vector3.new(0, 0, 1), bR + 4.5
                            end
                            return false, nil, nil, 0
                        end
                        if not proj.onlyExplosion then
                            local segDir = seg / segLen
                            local projT = math.clamp((myPos - prev):Dot(segDir), 0, segLen)
                            local closest = prev + segDir * projT
                            if (myPos - closest).Magnitude <= hitR then
                                local eta = math.max(0, (s - 1) * dt + (projT / segLen) * dt) + delayWait
                                local flatDir = Vector3.new(segDir.X, 0, segDir.Z)
                                if flatDir.Magnitude < 0.05 then flatDir = Vector3.new(0, 0, 1) else flatDir = flatDir.Unit end
                                local right = Vector3.new(-flatDir.Z, 0, flatDir.X)
                                local sideSign = ((myPos - closest):Dot(right) >= 0) and 1 or -1
                                return true, eta, (right * sideSign).Unit, hitR + 4.5
                            end
                        end
                    end
                    prev = nxt
                end
                if proj.burstR and horizon >= (remLife - 0.02) and (myPos - prev).Magnitude <= (proj.burstR + 2.2) then
                    local away = Vector3.new(myPos.X - prev.X, 0, myPos.Z - prev.Z)
                    return true, remLife + delayWait, (away.Magnitude > 0.05) and away.Unit or Vector3.new(0, 0, 1), proj.burstR + 4.5
                end
                return false, nil, nil, 0
            end

            if proj.vel < 3.0 then
                local chkR = math.max(hitR, (proj.burstR or 0) + 2.2)
                local d = (myPos - pPos).Magnitude
                if d <= (chkR + 1.5) then
                    local away = Vector3.new(myPos.X - pPos.X, 0, myPos.Z - pPos.Z)
                    return true, 0.05, (away.Magnitude > 0.05) and away.Unit or Vector3.new(0, 0, 1), chkR + 4
                end
                return false, nil, nil, 0
            end

            -- 5. Straight-line / Raycast / 3-Axis Box + OnDestroyed AoE Explosion Check!
            local dir = proj.dir
            local spd = math.max(10, proj.liveSpd or proj.vel)
            local maxTravel = spd * math.max(0.02, remLife - delayWait)
            local toMe = myPos - pPos
            local along = toMe:Dot(dir)

            if not proj.onlyExplosion and along >= -2.5 and along <= (maxTravel + effL + 2.0) then
                local closest = pPos + dir * math.max(0, along)
                local diff = myPos - closest
                local perpXZ = Vector3.new(diff.X, 0, diff.Z).Magnitude
                local perpY = math.abs(diff.Y)
                if perpXZ <= (effW + latPad) and perpY <= (effH + 2.6) then
                    -- CRITICAL: Subtract effL (depth along flight axis), NOT effW (width)! Fixes Sea Quake 400ms early fire!
                    local eta = math.max(0, (along - effL) / spd) + delayWait
                    local flatDir = Vector3.new(dir.X, 0, dir.Z)
                    if flatDir.Magnitude < 0.05 then flatDir = Vector3.new(0, 0, 1) else flatDir = flatDir.Unit end
                    local right = Vector3.new(-flatDir.Z, 0, flatDir.X)
                    local sideSign = (diff:Dot(right) >= 0) and 1 or -1
                    return true, eta, (right * sideSign).Unit, ((effW + latPad) - perpXZ) + 5.0
                end
            end

            -- OnDestroyed / OnImpact Explosion Check (Amaterasu, Flame Emperor, Pheasant Beak, Flying Dragon Blaze, Bubble Bat, Fire Fist, Rankyaku Midair!)
            if proj.burstR then
                local rayParams = getProjMapRayParams()
                local mapHit = Workspace:Raycast(pPos, dir * maxTravel, rayParams)
                local endPos = mapHit and mapHit.Position or (pPos + dir * maxTravel)
                local endDist = (endPos - pPos).Magnitude
                local endEta = (endDist / spd) + delayWait
                local bR = proj.burstR + 2.2
                if (myPos - endPos).Magnitude <= bR then
                    local away = Vector3.new(myPos.X - endPos.X, 0, myPos.Z - endPos.Z)
                    return true, endEta, (away.Magnitude > 0.05) and away.Unit or Vector3.new(0, 0, 1), bR + 4.5
                end
            end
            return false, nil, nil, 0
        end

        local function installProjectiles()
            local IGNORED_PROJ = {
                ["Blood"] = true, ["TestProjectile"] = true, ["ReactProjectile"] = true,
                ["DeckCannonball"] = true, -- ShipGunnery hull/sea-beast shot (no direct player ApplyDamage)
            }
            local HEAVY_DODGE_PROJ = {
                ["Flame Emperor"] = true, ["Crocodile Sandstorm"] = true,
                ["Mixed Bumaki"] = true, ["Sea Quake"] = true, ["Legacy Sea Quake"] = true,
                ["Cannonball"] = true, ["DoubleUpBomb"] = true, ["Fireflies"] = true,
                ["Amaterasu"] = true, -- OnDestroyed-only Radius~14 explosion + KB 25
            }
            -- ONLY single-instance multi-hit ApplyDamage projectiles! (Removed false-positive Water Spit!)
            local MULTI_HIT_PROJ = {
                ["36 Pound Phoenix"] = { hits = 3, interval = 0.15 },
                ["Crocodile Sandstorm"] = { hits = 2, interval = 0.40, onlyWhenBlocked = true },
            }
            -- Multi-projectile rapid volleys (< 0.14s apart): enable 0.085s gap + ReTap WITHOUT fake follow-ups!
            local VOLLEY_PROJ = {
                ["Water Bullets"] = true, ["Flame Higan"] = true, ["Sacred Jewel"] = true,
                ["Divine Rain"] = true, ["Feather Volley"] = true, ["Fireflies"] = true,
                ["Bullet"] = true, ["Ice Ball"] = true, ["Bandit King Slash"] = true,
                ["Crocodile Sand Fan"] = true, ["Creature Feather"] = true, ["Shimi Daikon"] = true,
            }
            -- OnDestroyed / OnImpact RadiusBounds AoE explosions!
            local EXPLOSION_PROJ = {
                ["Flame Emperor"]        = { onDestroyed = true, burstR = 26.0, scaleWithVisual = true },
                ["Amaterasu"]            = { onDestroyed = true, burstR = 14.0, onlyExplosion = true },
                ["DoubleUpBomb"]         = { onDestroyed = true, burstR = 15.0, groundStop = true },
                ["Cannonball"]           = { onDestroyed = true, burstR = 9.0,  groundStop = true },
                ["Flying Dragon Blaze"]  = { onDestroyed = true, burstR = 11.0, scaleWithVisual = true },
                ["Pheasant Beak"]        = { onDestroyed = true, burstR = 9.5,  scaleWithVisual = true, minBurstR = 6.0 },
                ["Legacy Pheasant Beak"] = { onDestroyed = true, burstR = 18.0 },
                ["Fireflies"]            = { onDestroyed = true, burstR = 5.0 },
                ["Fire Fist"]            = { onImpact = true,    burstR = 10.0, scaleWithVisual = true },
                ["Bubble Bat"]           = { onDestroyed = true, onImpact = true, burstR = 5.0 },
                ["Water Spit"]           = { onDestroyed = true, burstR = 7.5,  groundStop = true },
                ["Rankyaku"]             = { onDestroyed = true, burstR = 11.0, onlyIfMidair = true },
            }
            -- Client-side +0.5s Lifetime inflation fix (OnCreated resets a2.Lifetime on server)
            local CLIENT_LIFETIME_DELTA = {
                ["Flame Coat"] = -0.5,
                ["Flame Higan"] = -0.5,
            }

            local mods = ReplicatedStorage:FindFirstChild("Modules")
            local shared = mods and mods:FindFirstChild("Shared")
            local bezierMod = shared and shared:FindFirstChild("Bezier")
            local BezierLib = nil
            if bezierMod and bezierMod:IsA("ModuleScript") then
                local okB, bLib = pcall(require, bezierMod)
                if okB and type(bLib) == "table" and type(bLib.new) == "function" then
                    BezierLib = bLib
                end
            end

            local projRoot = shared and shared:FindFirstChild("Projectiles")
            local defsFolder = projRoot and projRoot:FindFirstChild("Definitions")
            if defsFolder then
                for _, desc in ipairs(defsFolder:GetDescendants()) do
                    if desc:IsA("ModuleScript") and not IGNORED_PROJ[desc.Name] then
                        local okD, def = pcall(require, desc)
                        if okD and type(def) == "table" then
                            local props = type(def.Properties) == "table" and def.Properties or {}
                            local isRay = (def.EntityDetectionType == "Raycast")
                            local baseRad = tonumber(props.Radius) or tonumber(def.Radius)
                            local halfW, halfH, halfL
                            if baseRad then
                                halfW, halfH, halfL = baseRad, baseRad, baseRad
                            else
                                local pw = tonumber(props.Width) or 0
                                local ph = tonumber(props.Height) or pw
                                local pr = tonumber(props.Range) or 0
                                if isRay then
                                    halfW = math.max(pw * 0.5, 1.5)
                                    halfH = math.max(ph * 0.5, 1.5)
                                    halfL = math.max(pr * 0.5, 1.5)
                                else
                                    halfW = math.max(pw * 0.5, 2.0)
                                    halfH = math.max(ph * 0.5, 2.0)
                                    halfL = math.max(pr * 0.5, 1.0)
                                end
                            end
                            local rawLife = tonumber(def.Lifetime) or 1.2
                            local lifeFix = CLIENT_LIFETIME_DELTA[desc.Name]
                            if lifeFix then rawLife = math.max(0.08, rawLife + lifeFix) end
                            local isMulti = (tonumber(def.MultiHitRate) ~= nil and tonumber(def.MultiHitRate) > 0)
                            PE.projDefs[desc.Name] = {
                                vel = tonumber(def.Velocity) or 100,
                                lifetime = rawLife,
                                gravity = tonumber(def.Gravity) or 0,
                                delayStep = tonumber(def.DelayStep) or 0,
                                halfW = halfW, halfH = halfH, halfL = halfL,
                                radius = math.max(halfW, halfL),
                                isRaycast = isRay,
                                multiHit = isMulti,
                                incProps = type(def.IncreaseProperties) == "table" and def.IncreaseProperties or nil,
                                heavy = HEAVY_DODGE_PROJ[desc.Name] == true or isMulti or halfW >= 12,
                            }
                            PE.projDefCount = PE.projDefCount + 1
                        end
                    end
                end
            end

            local simMod = projRoot and projRoot:FindFirstChild("Simulation")
            if not simMod or not simMod:IsA("ModuleScript") then return end
            local okS, Sim = pcall(require, simMod)
            if not okS or type(Sim) ~= "table" or type(Sim.Simulate) ~= "function" then return end
            PE.projSimMod = Sim
            if S.hookedProjSim then return end

            local origSim = Sim.Simulate
            local origSteer = type(Sim.Steer) == "function" and Sim.Steer or nil
            local origApplySteer = type(Sim.ApplySteer) == "function" and Sim.ApplySteer or nil
            S.hookedProjSim = { mod = Sim, orig = origSim, origSteer = origSteer, origApplySteer = origApplySteer }

            -- EXACT Simulation.Simulate signature: (caster, projType, origin, dir, overrides, attackData, serverStart, projId)
            Sim.Simulate = function(caster, projType, origin, dir, overrides, attackData, serverStart, projId, ...)
                if S.live and not S.unloading and E.FourBluesLoadEpoch == loadEpoch then
                    pcall(function()
                        local pName = tostring(projType or "")
                        if IGNORED_PROJ[pName] then return end
                        if caster and caster == getChar() then return end
                        if typeof(origin) ~= "Vector3" or typeof(dir) ~= "Vector3" or dir.Magnitude < 0.01 then return end
                        local def = PE.projDefs[pName] or {}
                        local ov = (type(overrides) == "table") and overrides or nil
                        local vel = (ov and tonumber(ov.Velocity)) or def.vel or 100
                        local life = (ov and tonumber(ov.Lifetime)) or def.lifetime or 1.2
                        local grav = (ov and tonumber(ov.Gravity)) or def.gravity or 0
                        local delayStep = (ov and tonumber(ov.DelayStep)) or def.delayStep or 0
                        local visScale = (ov and tonumber(ov.VisualScale) and ov.VisualScale > 0) and ov.VisualScale or 1

                        local ovProps = (ov and type(ov.Properties) == "table") and ov.Properties or nil
                        local ovTopRad = ov and tonumber(ov.Radius) or nil
                        local halfW, halfH, halfL = def.halfW or 3.5, def.halfH or 3.5, def.halfL or 3.5
                        if ovProps then
                            if tonumber(ovProps.Radius) then
                                local r = tonumber(ovProps.Radius)
                                halfW, halfH, halfL = r, r, r
                            else
                                if tonumber(ovProps.Width) then halfW = tonumber(ovProps.Width) * 0.5 end
                                if tonumber(ovProps.Height) then halfH = tonumber(ovProps.Height) * 0.5 end
                                if tonumber(ovProps.Range) then halfL = tonumber(ovProps.Range) * 0.5 end
                            end
                        elseif ovTopRad then
                            halfW, halfH, halfL = ovTopRad, ovTopRad, ovTopRad
                        elseif visScale ~= 1 and (pName == "Pheasant Beak" or pName == "Sea Quake" or pName == "Fire Fist") then
                            local factor = (pName == "Pheasant Beak") and (visScale / 0.45) or visScale
                            halfW, halfH, halfL = halfW * factor, halfH * factor, halfL * factor
                        end

                        local expSpec = EXPLOSION_PROJ[pName]
                        local burstR = nil
                        local onlyExplosion = false
                        if expSpec and (not expSpec.onlyIfMidair or (ov and ov.Midair == true)) then
                            burstR = expSpec.burstR
                            onlyExplosion = expSpec.onlyExplosion == true
                            if expSpec.scaleWithVisual and visScale ~= 1 then
                                if pName == "Pheasant Beak" then
                                    burstR = math.max(21 * visScale, expSpec.minBurstR or 6.0)
                                else
                                    burstR = burstR * math.clamp(visScale, 0.5, 2.5)
                                end
                            end
                        end

                        local curveTravel = (ov and tonumber(ov.CurveTravelTime)) or nil
                        local curveLanding = (ov and typeof(ov.CurveLanding) == "Vector3") and ov.CurveLanding or nil
                        local curveArm = (ov and tonumber(ov.CurveArmTime)) or (curveTravel and math.min(0.3, curveTravel * 0.45)) or nil
                        local outSeconds = (ov and tonumber(ov.OutSeconds)) or nil
                        if pName == "Boomerang" and outSeconds and outSeconds > 0 then
                            life = math.min(life, outSeconds) -- Outbound ONLY! Return leg never damages
                        elseif pName == "Fireflies" and curveTravel and curveTravel > 0 then
                            life = math.min(life, curveTravel + 0.08)
                        end

                        local bezierObj = nil
                        if BezierLib and ov and type(ov.BezierPoints) == "table" and #ov.BezierPoints >= 2 then
                            local okB, bObj = pcall(BezierLib.new, table.unpack(ov.BezierPoints))
                            if okB and bObj then bezierObj = bObj end
                        end
                        local homingUs = false
                        local autoT = ov and ov.AutoTrackedTarget or nil
                        local myC = getChar()
                        if myC and typeof(autoT) == "Instance" and (autoT == myC or autoT:IsDescendantOf(myC)) then
                            homingUs = true
                        end
                        local now = os.clock()
                        local elapsed = (type(serverStart) == "number") and math.clamp(Workspace:GetServerTimeNow() - serverStart, 0, life) or 0
                        local remLife = math.max(0.05, life - elapsed)
                        -- When a Bezier homing projectile spawns (e.g. Charged Flying Dragon Blaze), cancel stale Anim threat!
                        if bezierObj and caster then
                            for _, pend in ipairs(PE.pending) do
                                if not pend.cancelled and pend.attacker == caster and pend.deferToProjWhenCharged then
                                    pend.cancelled = true
                                end
                            end
                        end
                        -- Only calibrate non-charged, non-Bezier projectile cast AnimIDs!
                        if caster and not bezierObj and not (ov and ov.DelayStep) then
                            local act = PE.activeAnims[caster]
                            if act and act.entry and not act.entry.isChargeSkill and not act.entry.isGunM1 then
                                calibrateFromEmpiricalImpact(caster, now - elapsed, "TELEGRAPH")
                            end
                        end
                        local rad = math.clamp(math.max(halfW, halfL), 1.5, 30)
                        local incProps = (ov and type(ov.IncreaseProperties) == "table" and ov.IncreaseProperties) or def.incProps
                        local realId = projId
                        local key = realId or (pName .. "_" .. tostring(now))
                        PE.activeProjectiles[key] = {
                            id = realId, caster = caster, name = pName,
                            origin = origin, dir = dir.Unit,
                            vel = math.max(0.01, vel), liveSpd = math.max(0.01, vel),
                            liveVelVec = dir.Unit * math.max(0.01, vel),
                            gravity = grav, delayStep = delayStep,
                            bezier = bezierObj, homingUs = homingUs,
                            totalLife = life,
                            halfW = math.clamp(halfW, 1.0, 30),
                            halfH = math.clamp(halfH, 1.0, 30),
                            halfL = math.clamp(halfL, 1.0, 30),
                            radius = rad,
                            isRaycast = def.isRaycast == true,
                            incProps = incProps,
                            burstR = burstR,
                            onlyExplosion = onlyExplosion,
                            curveTravel = curveTravel,
                            curveLanding = curveLanding,
                            curveArm = curveArm,
                            heavy = def.heavy == true or (ovTopRad and ovTopRad >= 12) or halfW >= 12,
                            multiSpec = MULTI_HIT_PROJ[pName],
                            startedAt = now - elapsed, expiresAt = now + remLife,
                            prevPos = origin, prevAt = now, parried = false, nilFrames = 0,
                        }
                    end)
                end
                return origSim(caster, projType, origin, dir, overrides, attackData, serverStart, projId, ...)
            end

            if origSteer then
                Sim.Steer = function(projId, newDir, a3, a4, ...)
                    if S.live and not S.unloading and projId and PE.activeProjectiles[projId] then
                        pcall(function()
                            if typeof(newDir) == "Vector3" and newDir.Magnitude > 0.01 then
                                local pr = PE.activeProjectiles[projId]
                                pr.dir = newDir.Unit
                                pr.liveVelVec = pr.dir * pr.liveSpd
                            end
                        end)
                    end
                    return origSteer(projId, newDir, a3, a4, ...)
                end
            end

            if origApplySteer then
                Sim.ApplySteer = function(projId, newOrigin, newDir, ts, ...)
                    if S.live and not S.unloading and projId and PE.activeProjectiles[projId] then
                        pcall(function()
                            local pr = PE.activeProjectiles[projId]
                            local now = os.clock()
                            if typeof(newOrigin) == "Vector3" then
                                pr.origin = newOrigin
                                pr.prevPos = newOrigin
                                pr.prevAt = now
                                if (pr.delayStep or 0) == 0 and not pr.incProps then
                                    pr.startedAt = now
                                end
                            end
                            if typeof(newDir) == "Vector3" and newDir.Magnitude > 0.01 then
                                pr.dir = newDir.Unit
                                pr.liveVelVec = pr.dir * pr.liveSpd
                            end
                        end)
                    end
                    return origApplySteer(projId, newOrigin, newDir, ts, ...)
                end
            end

            addConn(RunService.Heartbeat:Connect(function()
                if not S.live or S.unloading or E.FourBluesLoadEpoch ~= loadEpoch then return end
                if not next(PE.activeProjectiles) then return end
                local now = os.clock()
                local hrp = getHRP()
                local pingSec = S.parry.pingComp and getPingSec() or 0
                local leadSec = math.clamp(((S.parry.leadMs or 65) / 1000) + (pingSec * 0.52), 0.035, 0.34)

                for key, proj in pairs(PE.activeProjectiles) do
                    local dead = (now > proj.expiresAt)
                    local pPos = nil
                    if not dead and proj.id and type(Sim.GetPosition) == "function" then
                        local okP, resP = pcall(Sim.GetPosition, proj.id)
                        if okP and typeof(resP) == "Vector3" then
                            pPos = resP
                            proj.nilFrames = 0
                            local dt = now - (proj.prevAt or now)
                            if dt >= 0.012 and proj.prevPos then
                                if (now - proj.startedAt) >= (proj.delayStep or 0) then
                                    local dv = pPos - proj.prevPos
                                    if dv.Magnitude > 0.15 then
                                        local vVec = dv / dt
                                        proj.liveVelVec = vVec
                                        proj.liveSpd = math.clamp(vVec.Magnitude, 5, 1200)
                                        proj.dir = vVec.Unit
                                    end
                                end
                                proj.prevPos = pPos
                                proj.prevAt = now
                            end
                        else
                            proj.nilFrames = (proj.nilFrames or 0) + 1
                            if proj.nilFrames >= 4 then dead = true end
                        end
                    end

                    if dead then
                        PE.activeProjectiles[key] = nil
                    elseif hrp and S.parry.autoParry and S.parry.parryProjectiles and not proj.parried then
                        local moveElapsed = math.max(0, (now - proj.startedAt) - (proj.delayStep or 0))
                        pPos = pPos or (proj.origin + proj.dir * (proj.vel * moveElapsed))
                        local inPath, eta, evadeDir, exitDist = predictProjIntercept(proj, pPos, hrp.Position, now)
                        if inPath and eta then
                            if S.parry.pauseM1ForParry and eta <= 0.36 then
                                S.parry.parryingUntil = math.max(S.parry.parryingUntil or 0, now + eta + 0.14)
                            end
                            local action = (proj.heavy and S.parry.dodgeHeavyProj) and "Dodge" or "Block"
                            local triggerWin = (action == "Dodge") and math.max(leadSec + 0.08, 0.18) or leadSec
                            if eta <= triggerWin then
                                local isVolley = VOLLEY_PROJ[proj.name] == true
                                local ms = proj.multiSpec
                                if ms and ms.onlyWhenBlocked and action ~= "Block" then ms = nil end
                                local holdT = ms and math.min((S.parry.holdMs or 130) / 1000, math.max(0.085, ms.interval - 0.045))
                                    or math.clamp((S.parry.holdMs or 130) / 1000, 0.10, 0.28)
                                local fired = executeDefense(action, proj.caster, "Proj:" .. proj.name, {
                                    holdSec = holdT,
                                    facePos = pPos, evadeDir = evadeDir, exitDist = exitDist, hb = "Proj",
                                    multiHit = (ms ~= nil) or isVolley,
                                })
                                if fired then
                                    proj.parried = true
                                    -- Cancel stale isProjCast AnimID threats from this caster so AnimID never double-blocks!
                                    if proj.caster then
                                        for _, pend in ipairs(PE.pending) do
                                            if not pend.cancelled and pend.attacker == proj.caster and pend.isProjCast and math.abs((pend.hitAt or now) - (now + eta)) <= 0.45 then
                                                pend.cancelled = true
                                            end
                                        end
                                    end
                                    -- Multi-hit projectiles (e.g. 36 Pound Phoenix 3x every 0.15s): queue remaining ticks!
                                    if action == "Block" and ms and ms.hits > 1 then
                                        enqueueThreat({
                                            attacker = proj.caster,
                                            hitAt = now + eta + ms.interval,
                                            actionType = "Block",
                                            source = "Proj:" .. proj.name .. "(Multi)",
                                            priority = 4,
                                            hasGroundGeo = true,
                                            range = 85,
                                            aoe = true,
                                            requireFacing = false,
                                            holdSec = holdT,
                                            multiHits = ms.hits - 1,
                                            multiInterval = ms.interval,
                                            isMultiFollowup = true,
                                        })
                                    end
                                end
                            end
                        end
                    end
                end
            end))
        end
        installProjectiles()

        -- ====================================================================
        -- 7. FLOATING PARRY LOG HUD (Draggable Live Millisecond Telemetry Overlay)
        -- ====================================================================
        local function installParryLogHud()
            local function destroyHud()
                if PE.hudGui then
                    pcall(function() PE.hudGui:Destroy() end)
                    PE.hudGui = nil
                    PE.hudHeader = nil
                    PE.hudBody = nil
                end
            end
            PE.destroyParryHud = destroyHud

            local function ensureHud()
                if PE.hudGui and PE.hudGui.Parent then return PE.hudGui end
                local parentGui = nil
                pcall(function() parentGui = (type(gethui) == "function" and gethui()) or CoreGui end)
                if not parentGui then parentGui = LocalPlayer:FindFirstChildOfClass("PlayerGui") end
                if not parentGui then return nil end

                local old = parentGui:FindFirstChild("BeverlyParryLogHUD")
                if old then old:Destroy() end

                local sg = Instance.new("ScreenGui")
                sg.Name = "BeverlyParryLogHUD"
                sg.ResetOnSpawn = false
                sg.DisplayOrder = 50
                sg.Parent = parentGui

                local frame = Instance.new("Frame")
                frame.Name = "Main"
                frame.Size = UDim2.fromOffset(470, 225)
                frame.Position = UDim2.new(1, -485, 0, 75)
                frame.BackgroundColor3 = Color3.fromRGB(13, 16, 24)
                frame.BackgroundTransparency = 0.16
                frame.BorderSizePixel = 0
                frame.Active = true
                frame.Draggable = true
                frame.Parent = sg
                local corner = Instance.new("UICorner")
                corner.CornerRadius = UDim.new(0, 7)
                corner.Parent = frame
                local stroke = Instance.new("UIStroke")
                stroke.Color = Color3.fromRGB(70, 195, 255)
                stroke.Transparency = 0.45
                stroke.Thickness = 1.2
                stroke.Parent = frame

                local hdr = Instance.new("TextLabel")
                hdr.Name = "Header"
                hdr.Size = UDim2.new(1, -16, 0, 24)
                hdr.Position = UDim2.fromOffset(8, 5)
                hdr.BackgroundTransparency = 1
                hdr.Font = Enum.Font.GothamBold
                hdr.TextSize = 12
                hdr.TextXAlignment = Enum.TextXAlignment.Left
                hdr.TextColor3 = Color3.fromRGB(115, 225, 255)
                hdr.Text = "PARRY LOG | Idle"
                hdr.Parent = frame

                local body = Instance.new("TextLabel")
                body.Name = "Body"
                body.Size = UDim2.new(1, -16, 1, -36)
                body.Position = UDim2.fromOffset(8, 30)
                body.BackgroundTransparency = 1
                body.Font = Enum.Font.Code
                body.TextSize = 11
                body.TextXAlignment = Enum.TextXAlignment.Left
                body.TextYAlignment = Enum.TextYAlignment.Top
                body.TextWrapped = false
                body.ClipsDescendants = true
                body.TextColor3 = Color3.fromRGB(225, 232, 245)
                body.Text = "Waiting for combat events..."
                body.Parent = frame

                PE.hudGui = sg
                PE.hudHeader = hdr
                PE.hudBody = body
                return sg
            end

            function PE.setParryHudVisible(show)
                if show then
                    local g = ensureHud()
                    if g then g.Enabled = true end
                    PE.logDirty = true
                else
                    if PE.hudGui then PE.hudGui.Enabled = false end
                end
            end

            -- Fast lightweight refresh (0.15s) for HUD + in-tab log labels when dirty
            addConn(RunService.Heartbeat:Connect(function()
                if not S.live or S.unloading or E.FourBluesLoadEpoch ~= loadEpoch then return end
                if not PE.logDirty then return end
                PE.logDirty = false
                local summary = PE.getLogSummaryText()
                local recent = PE.getRecentLogsText(12)
                if PE.hudGui and PE.hudGui.Enabled then
                    if PE.hudHeader then PE.hudHeader.Text = "PARRY LOG  |  " .. summary end
                    if PE.hudBody then PE.hudBody.Text = recent end
                end
                if S._factionUI then
                    if S._factionUI.parryLogSummary then
                        pcall(function() S._factionUI.parryLogSummary:SetText(summary) end)
                    end
                    if S._factionUI.parryLogText then
                        pcall(function() S._factionUI.parryLogText:SetText(PE.getRecentLogsText(8)) end)
                    end
                end
            end))
        end
        installParryLogHud()

        -- ====================================================================
        -- 8. 3D LIVE ATTACK HITBOX VISUALIZER (100% Aligned with evalAttackHitbox!)
        -- ====================================================================
        local function installVisualizer()
            local vizFolder = nil
            local partPool = {}
            local labelPool = {}
            local vizActiveParts = 0
            local vizActiveLabels = 0

            local function ensureVizFolder()
                local cam = Workspace.CurrentCamera
                if not cam then return nil end
                if vizFolder and vizFolder.Parent == cam then return vizFolder end
                local existing = cam:FindFirstChild("BeverlyHitboxViz")
                if existing then existing:Destroy() end
                vizFolder = Instance.new("Folder")
                vizFolder.Name = "BeverlyHitboxViz"
                vizFolder.Parent = cam
                table.clear(partPool)
                table.clear(labelPool)
                return vizFolder
            end

            local function clearHitboxViz()
                PE.vizCount = 0
                if vizFolder then
                    pcall(function() vizFolder:Destroy() end)
                    vizFolder = nil
                end
                table.clear(partPool)
                table.clear(labelPool)
            end
            PE.clearHitboxViz = clearHitboxViz

            local function allocPart(shapeEnum, cf, size, color, trans, outlineTrans)
                local folder = ensureVizFolder()
                if not folder then return nil end
                vizActiveParts = vizActiveParts + 1
                local p = partPool[vizActiveParts]
                if not p or not p.Parent then
                    p = Instance.new("Part")
                    p.Name = "HB_" .. tostring(vizActiveParts)
                    p.Anchored = true
                    p.CanCollide = false
                    p.CanTouch = false
                    p.CanQuery = false
                    p.CastShadow = false
                    p.Material = Enum.Material.ForceField
                    p.TopSurface = Enum.SurfaceType.Smooth
                    p.BottomSurface = Enum.SurfaceType.Smooth
                    local sb = Instance.new("SelectionBox")
                    sb.Name = "Outline"
                    sb.LineThickness = 0.045
                    sb.SurfaceTransparency = 1
                    sb.Adornee = p
                    sb.Parent = p
                    p.Parent = folder
                    partPool[vizActiveParts] = p
                end
                if p.Shape ~= shapeEnum then p.Shape = shapeEnum end
                p.Size = size
                p.CFrame = cf
                p.Color = color
                p.Transparency = trans
                local sb = p:FindFirstChild("Outline")
                if sb then
                    sb.Color3 = color
                    sb.Transparency = outlineTrans or 0.15
                end
                return p
            end

            local function allocLabel(worldPos, text, color)
                local folder = ensureVizFolder()
                if not folder then return nil end
                vizActiveLabels = vizActiveLabels + 1
                local holder = labelPool[vizActiveLabels]
                if not holder or not holder.Parent then
                    holder = Instance.new("Part")
                    holder.Name = "HBL_" .. tostring(vizActiveLabels)
                    holder.Anchored = true
                    holder.CanCollide = false
                    holder.CanTouch = false
                    holder.CanQuery = false
                    holder.Transparency = 1
                    holder.Size = Vector3.new(0.2, 0.2, 0.2)
                    local bb = Instance.new("BillboardGui")
                    bb.Name = "Tag"
                    bb.Size = UDim2.fromOffset(250, 26)
                    bb.StudsOffset = Vector3.new(0, 2.2, 0)
                    bb.AlwaysOnTop = true
                    bb.MaxDistance = 140
                    local lbl = Instance.new("TextLabel")
                    lbl.Name = "Txt"
                    lbl.BackgroundColor3 = Color3.fromRGB(12, 14, 20)
                    lbl.BackgroundTransparency = 0.35
                    lbl.Size = UDim2.fromScale(1, 1)
                    lbl.Font = Enum.Font.GothamBold
                    lbl.TextSize = 12
                    lbl.TextStrokeTransparency = 0.4
                    lbl.Parent = bb
                    local corner = Instance.new("UICorner")
                    corner.CornerRadius = UDim.new(0, 4)
                    corner.Parent = lbl
                    bb.Parent = holder
                    holder.Parent = folder
                    labelPool[vizActiveLabels] = holder
                end
                holder.CFrame = CFrame.new(worldPos)
                local bb = holder:FindFirstChild("Tag")
                local lbl = bb and bb:FindFirstChild("Txt")
                if lbl then
                    lbl.Text = text
                    lbl.TextColor3 = color
                    bb.Enabled = true
                end
                return holder
            end

            local function hideUnusedViz()
                for i = vizActiveParts + 1, #partPool do
                    local p = partPool[i]
                    if p and p.Parent then
                        p.Transparency = 1
                        p.CFrame = CFrame.new(0, -9000, 0)
                        local sb = p:FindFirstChild("Outline")
                        if sb then sb.Transparency = 1 end
                    end
                end
                for i = vizActiveLabels + 1, #labelPool do
                    local h = labelPool[i]
                    if h and h.Parent then
                        local bb = h:FindFirstChild("Tag")
                        if bb then bb.Enabled = false end
                    end
                end
            end

            local function getKindColor(kindStr, actionType)
                local k = string.lower(tostring(kindStr or ""))
                if actionType == "Dodge" or k == "unparryable" or k == "grab" or k == "crimson" or k == "blue" or k == "red" then
                    return Color3.fromRGB(255, 50, 75)
                elseif k == "guardbreak" or k == "unblockable" or k == "orange" then
                    return Color3.fromRGB(255, 170, 45)
                end
                return Color3.fromRGB(70, 235, 255)
            end

            local function drawCircleZone(centerPos, radius, color, inBox)
                local r = math.max(1.5, radius)
                local cf = CFrame.new(centerPos.X, centerPos.Y - 2.3, centerPos.Z) * CFrame.Angles(0, 0, math.rad(90))
                allocPart(Enum.PartType.Cylinder, cf, Vector3.new(0.45, r * 2, r * 2), color, inBox and 0.42 or 0.72, inBox and 0.05 or 0.35)
            end

            local function drawBoxZone(centerPos, fwd, length, width, color, inBox)
                local base = Vector3.new(centerPos.X, centerPos.Y - 2.3, centerPos.Z)
                allocPart(Enum.PartType.Block, CFrame.lookAt(base, base + fwd), Vector3.new(math.max(2, width), 0.45, math.max(2, length)), color, inBox and 0.42 or 0.72, inBox and 0.05 or 0.35)
            end

            local function drawConeZone(apexPos, fwd, radius, arcDeg, color, inBox)
                local slices = 5
                local halfArc = math.rad(math.clamp(arcDeg * 0.5, 10, 170))
                local sliceArc = (halfArc * 2) / slices
                local sliceW = math.max(1.5, 2 * radius * math.tan(sliceArc * 0.5))
                local baseY = apexPos.Y - 2.3
                for s = 1, slices do
                    local angle = -halfArc + sliceArc * (s - 0.5)
                    local dir = (CFrame.fromAxisAngle(Vector3.yAxis, angle):VectorToWorldSpace(fwd))
                    dir = Vector3.new(dir.X, 0, dir.Z).Unit
                    local mid = Vector3.new(apexPos.X, baseY, apexPos.Z) + dir * (radius * 0.5)
                    allocPart(Enum.PartType.Block, CFrame.lookAt(mid, mid + dir), Vector3.new(sliceW * 0.58, 0.42, radius), color, inBox and 0.46 or 0.75, inBox and 0.12 or 0.45)
                end
            end

            local function drawEvadeArrow(hrp, evadeDir, exitDist)
                if not hrp or not evadeDir then return end
                local evLen = math.clamp(exitDist or 10, 5, 16)
                local evMid = Vector3.new(hrp.Position.X, hrp.Position.Y - 2.0, hrp.Position.Z) + evadeDir * (evLen * 0.5)
                allocPart(Enum.PartType.Block, CFrame.lookAt(evMid, evMid + evadeDir), Vector3.new(1.1, 0.35, evLen), Color3.fromRGB(70, 255, 130), 0.25, 0.05)
            end

            addConn(RunService.RenderStepped:Connect(function()
                if not S.live or S.unloading or E.FourBluesLoadEpoch ~= loadEpoch then return end
                if not S.parry.viewHitbox then
                    if vizFolder then clearHitboxViz() end
                    return
                end

                local hrp = getHRP()
                local ents = Workspace:FindFirstChild("Entities")
                if not hrp or not ents then
                    vizActiveParts, vizActiveLabels = 0, 0
                    hideUnusedViz()
                    return
                end

                vizActiveParts, vizActiveLabels = 0, 0
                local drawnCount = 0
                local now = os.clock()
                local srvNow = Workspace:GetServerTimeNow()
                local maxScan = math.max(S.parry.range or 28, 36) + 28
                local myChar = getChar()

                local pendingByAtt = {}
                for _, item in ipairs(PE.pending) do
                    if not item.cancelled and item.attacker then
                        local prev = pendingByAtt[item.attacker]
                        if not prev or (item.hitAt < prev.hitAt) then pendingByAtt[item.attacker] = item end
                    end
                end

                for _, model in ipairs(ents:GetChildren()) do
                    if model ~= myChar and model:IsA("Model") and isAttackerAliveAndActive(model) then
                        local aHrp = model:FindFirstChild("HumanoidRootPart")
                        local aPos = aHrp and aHrp.Position or getModelPosition(model)
                        if aPos and (aPos - hrp.Position).Magnitude <= maxScan then
                            local lanes = parseGroundPath(model)
                            local pathDrawn = false
                            if lanes then
                                local kind = tostring(model:GetAttribute("TelegraphKind") or "Parryable")
                                local actType = classifyTelegraphKind(kind)
                                if actType then
                                    local col = getKindColor(kind, actType)
                                    for _, lane in ipairs(lanes) do
                                        if lane.hitAtServer >= (srvNow - 0.16) then
                                            local inL, evDir, exDist = evalGroundLane(lane, hrp.Position)
                                            local center = lane.originPos + lane.fwd * (lane.range * 0.5 + lane.offset)
                                            drawBoxZone(center, lane.fwd, lane.range + 5.2, lane.width + 5.2, col, inL)
                                            allocLabel(center + Vector3.new(0, 3.0, 0), string.format("Path[%s] %.2fs | %s", kind, math.max(0, lane.hitAtServer - srvNow), inL and "IN" or "OUT"), col)
                                            if inL and actType == "Dodge" then drawEvadeArrow(hrp, evDir, exDist) end
                                            pathDrawn = true
                                            drawnCount = drawnCount + 1
                                        end
                                    end
                                end
                            end

                            local shape = model:GetAttribute("GroundTelegraphShape")
                            local activeUntil = model:GetAttribute("TelegraphActiveUntil")
                            local gtKind = model:GetAttribute("TelegraphKind")
                            local gtFresh = (type(shape) == "string" and shape ~= "")
                                and (gtKind == nil or isCombatTelegraphKind(gtKind))
                                and (type(activeUntil) ~= "number" or activeUntil >= (srvNow - 0.18))
                            local pend = pendingByAtt[model]
                            local actAnim = PE.activeAnims[model]
                            local animPlaying, animRem = false, nil
                            if actAnim and actAnim.track and actAnim.entry then
                                pcall(function()
                                    if actAnim.track.IsPlaying then
                                        animPlaying = true
                                        local len, spd = actAnim.track.Length, math.abs(actAnim.track.Speed)
                                        local frac = PE.learned[actAnim.id] or actAnim.entry.hitFrac or 0.56
                                        if len > 0.10 and spd > 0.05 then
                                            animRem = ((len * frac) - actAnim.track.TimePosition) / spd
                                        end
                                    end
                                end)
                            end
                            local aState = model:GetAttribute("ServerState")
                            local stateAttacking = (aState == "Attacking" or aState == "CriticalAttacking" or aState == "Skill")

                            if gtFresh then
                                local kind = tostring(model:GetAttribute("TelegraphKind") or "Parryable")
                                local actType = classifyTelegraphKind(kind)
                                local col = getKindColor(kind, actType)
                                local inBox, evadeDir, _, _, exitDist = evalAttackHitbox(model, nil, true, false)

                                local originAttr = model:GetAttribute("GroundTelegraphOrigin")
                                local originPos = (typeof(originAttr) == "CFrame") and originAttr.Position or aPos
                                local baseLook = (typeof(originAttr) == "CFrame") and originAttr.LookVector
                                    or (aHrp and aHrp.CFrame.LookVector or Vector3.new(0, 0, -1))
                                local fwd = Vector3.new(baseLook.X, 0, baseLook.Z)
                                if fwd.Magnitude < 0.01 then fwd = Vector3.new(0, 0, -1) else fwd = fwd.Unit end
                                local bearing = tonumber(model:GetAttribute("GroundTelegraphBearing")) or 0
                                local lowShape = string.lower(shape)
                                if (lowShape == "cone" or typeof(originAttr) ~= "CFrame") and math.abs(bearing) > 0.01 then
                                    fwd = (CFrame.fromAxisAngle(Vector3.yAxis, -math.rad(bearing)):VectorToWorldSpace(fwd))
                                    fwd = Vector3.new(fwd.X, 0, fwd.Z).Unit
                                end
                                local offsetAttr = model:GetAttribute("GroundTelegraphOffset")
                                local scalarOff = 0
                                if type(offsetAttr) == "number" then
                                    scalarOff = offsetAttr
                                elseif typeof(offsetAttr) == "Vector3" and offsetAttr.Magnitude > 0.01 then
                                    originPos = CFrame.lookAt(originPos, originPos + fwd):PointToWorldSpace(offsetAttr)
                                end

                                local anchor = string.lower(tostring(model:GetAttribute("GroundTelegraphOriginAnchor") or "forward"))
                                local gtRange = tonumber(model:GetAttribute("GroundTelegraphRange")) or 16
                                local gtWidth = tonumber(model:GetAttribute("GroundTelegraphWidth")) or 10
                                local gtArc = tonumber(model:GetAttribute("GroundTelegraphArcDegrees")) or 90
                                local pad = 2.6

                                if lowShape == "box" or lowShape == "rectangle" or lowShape == "line" then
                                    local boxCenter = (anchor ~= "mob" and anchor ~= "center") and (originPos + fwd * (gtRange * 0.5 + scalarOff)) or originPos
                                    drawBoxZone(boxCenter, fwd, gtRange + pad * 2, gtWidth + pad * 2, col, inBox)
                                elseif lowShape == "cone" or lowShape == "wedge" or lowShape == "arc" then
                                    drawConeZone(originPos + fwd * scalarOff, fwd, gtRange + pad, gtArc, col, inBox)
                                else
                                    drawCircleZone(originPos + fwd * scalarOff, gtRange + pad, col, inBox)
                                end
                                local remStr = (type(activeUntil) == "number") and string.format("%.2fs", math.max(0, activeUntil - srvNow)) or "-"
                                allocLabel(originPos + Vector3.new(0, 3.2, 0), string.format("%s [%s] %s | %s", shape, kind, remStr, inBox and "IN" or "OUT"), col)
                                if inBox and actType == "Dodge" then drawEvadeArrow(hrp, evadeDir, exitDist) end
                                drawnCount = drawnCount + 1

                            elseif (not pathDrawn) and (animPlaying or pend or stateAttacking) then
                                local entry = (actAnim and actAnim.entry) or nil
                                local rng = (pend and pend.range) or (entry and entry.range) or (aState == "Skill" and 18 or 9.2)
                                local wid = (pend and pend.width) or (entry and entry.width) or 6.6
                                local lunge = (pend and pend.lunge) or (entry and entry.lunge) or 1.6
                                local isDash = (pend and pend.isDashMove) or (entry and entry.isDashMove) or false
                                local isAoe = (pend and pend.aoe) or (entry and entry.aoe) or (aState == "Skill" and not entry)
                                local actType = (pend and pend.actionType) or (entry and entry.action) or "Block"
                                local moveName = (pend and pend.source) or (entry and entry.name) or ("State:" .. tostring(aState))
                                local remVal = (pend and (pend.hitAt - now)) or animRem
                                local predRem = remVal and math.clamp(remVal, 0, 0.25) or 0.10
                                local col = getKindColor(moveName, actType)
                                local inBox, evadeDir, _, distVal, exitDist = evalAttackHitbox(model, rng, isAoe, not isAoe, wid, predRem, lunge, isDash)

                                local scale = getAttackerScale(model)
                                local aLook = aHrp and aHrp.CFrame.LookVector or Vector3.new(0, 0, -1)
                                local fwd = Vector3.new(aLook.X, 0, aLook.Z)
                                if fwd.Magnitude < 0.01 then fwd = Vector3.new(0, 0, -1) else fwd = fwd.Unit end
                                local lungeAdd = (S.parry.predictVelocity and predRem > 0.01 and isDash) and lunge or 0

                                if isAoe then
                                    drawCircleZone(aPos, rng * math.max(1, scale * 0.85) + 1.8 + (lungeAdd * 0.5), col, inBox)
                                else
                                    local reach = rng * math.max(1, scale * 0.88) + lungeAdd
                                    local backOverlap = 1.8 * scale
                                    local boxW = wid * math.max(1, scale * 0.88) + 2.8
                                    drawBoxZone(aPos + fwd * ((reach - backOverlap) * 0.5), fwd, reach + backOverlap, boxW, col, inBox)
                                end
                                local remStr = remVal and string.format("%.2fs", math.max(0, remVal)) or "live"
                                allocLabel(aPos + Vector3.new(0, 4.0, 0), string.format("%s | %s | d:%.1f | %s", tostring(moveName), remStr, distVal or 0, inBox and "IN" or "OUT"), col)
                                if inBox and actType == "Dodge" then drawEvadeArrow(hrp, evadeDir, exitDist) end
                                drawnCount = drawnCount + 1
                            end
                        end
                    end
                end

                local simMod = PE.projSimMod
                for _, proj in pairs(PE.activeProjectiles) do
                    if now <= proj.expiresAt then
                        local pPos = nil
                        if proj.id and simMod and type(simMod.GetPosition) == "function" then
                            local okP, resP = pcall(simMod.GetPosition, proj.id)
                            if okP and typeof(resP) == "Vector3" then pPos = resP end
                        end
                        local moveElapsed = math.max(0, (now - proj.startedAt) - (proj.delayStep or 0))
                        pPos = pPos or (proj.origin + proj.dir * (proj.vel * moveElapsed))
                        local inPath, eta, evadeDir, exitDist = predictProjIntercept(proj, pPos, hrp.Position, now)
                        local isHeavy = proj.heavy and S.parry.dodgeHeavyProj
                        local pCol = inPath and (isHeavy and Color3.fromRGB(255, 55, 80) or Color3.fromRGB(0, 255, 220)) or Color3.fromRGB(140, 180, 255)
                        local d = math.max(2, proj.radius * 2)
                        allocPart(Enum.PartType.Ball, CFrame.new(pPos), Vector3.new(d, d, d), pCol, inPath and 0.35 or 0.68, inPath and 0.05 or 0.35)
                        if proj.vel >= 3.0 then
                            local beamLen = math.clamp((proj.liveSpd or proj.vel) * math.max(0.08, math.min(0.65, proj.expiresAt - now)), 6, 75)
                            local beamMid = pPos + proj.dir * (beamLen * 0.5)
                            allocPart(Enum.PartType.Block, CFrame.lookAt(beamMid, beamMid + proj.dir), Vector3.new(d * 0.62, 0.35, beamLen), pCol, inPath and 0.60 or 0.85, 0.6)
                        end
                        allocLabel(pPos + Vector3.new(0, proj.radius + 2.0, 0), string.format("Proj:%s %s | %s", tostring(proj.name), eta and string.format("%.2fs", eta) or "-", inPath and (isHeavy and "DODGE" or "IN PATH") or "SAFE"), pCol)
                        if inPath and isHeavy then drawEvadeArrow(hrp, evadeDir, exitDist) end
                        drawnCount = drawnCount + 1
                    end
                end

                PE.vizCount = drawnCount
                hideUnusedViz()
            end))
        end
        installVisualizer()
    end
    _initParryEngine()
end

-- ============================================================================
-- LOCK-ON & TARGET AIM SYSTEM (CAMERA LOCK, FACE TARGET, SKILL/3D AIM)
-- ============================================================================
S._lockOn = {}
do
    local GuiService = game:GetService("GuiService")
    local StatsService = game:GetService("Stats")
    local CoreGui = game:GetService("CoreGui")

    local LOCK_CAM_BIND = "BeverlyLockOnCam"
    local LOCK_FACE_BIND = "BeverlyLockOnFace"

    local TargetLockMod, MouseMod, ConcealmentMod, InitiationMod
    pcall(function()
        local mods = ReplicatedStorage:WaitForChild("Modules", 5)
        local client = mods and mods:FindFirstChild("Client")
        local shared = mods and mods:FindFirstChild("Shared")
        if client and client:FindFirstChild("TargetLock") then
            TargetLockMod = require(client.TargetLock)
        end
        if shared then
            if shared:FindFirstChild("Mouse") then MouseMod = require(shared.Mouse) end
            if shared:FindFirstChild("Concealment") then ConcealmentMod = require(shared.Concealment) end
            if shared:FindFirstChild("InitiationIsolation") then InitiationMod = require(shared.InitiationIsolation) end
        end
    end)

    local currentTarget = nil
    local friendCache = {} -- [userId] = { val = bool, at = os.clock() }
    local friendPending = {}
    local cameraModuleCache = nil
    local camBound = false
    local faceBound = false
    local wrappedReqCF = nil
    local hasDrawingLocal = type(Drawing) == "table" or type(Drawing) == "function"

    local lockHighlight = nil
    local lockBillboard = nil
    local lockTitleLbl = nil
    local lockSubLbl = nil
    local fovCircle = nil
    local tracerLine = nil

    local function getAccentColor()
        local scheme = S.library and S.library.Scheme
        if scheme and typeof(scheme.AccentColor) == "Color3" then
            return scheme.AccentColor
        end
        return Color3.fromRGB(186, 187, 192)
    end

    local function getVisualParent()
        local p = nil
        pcall(function()
            if type(gethui) == "function" then p = gethui() end
        end)
        if not p then p = CoreGui end
        if not p then p = LocalPlayer:FindFirstChildOfClass("PlayerGui") end
        return p
    end

    local function getPingSeconds()
        local ok, val = pcall(function()
            local item = StatsService and StatsService.Network and StatsService.Network.ServerStatsItem and StatsService.Network.ServerStatsItem["Data Ping"]
            return item and item:GetValue() or 0
        end)
        if ok and type(val) == "number" and val == val then
            return math.clamp(val / 1000, 0, 0.5)
        end
        return 0
    end

    local function isPlayerFriendCached(plr)
        if not plr then return false end
        local uid = plr.UserId
        if not uid or uid <= 0 then return false end
        local now = os.clock()
        local rec = friendCache[uid]
        if rec and (now - rec.at) < 60 then
            return rec.val
        end
        if not friendPending[uid] then
            friendPending[uid] = true
            task.spawn(function()
                local ok, res = pcall(function()
                    return LocalPlayer:IsFriendsWith(uid)
                end)
                friendCache[uid] = { val = (ok and res == true), at = os.clock() }
                friendPending[uid] = nil
            end)
        end
        return rec and rec.val or false
    end

    local function getAimPart(entity)
        if not entity or not entity.Parent then return nil end
        local mode = S.lockOn.aimPart
        if mode == "Head" then
            return entity:FindFirstChild("Head") or entity:FindFirstChild("HumanoidRootPart")
        elseif mode == "Torso" then
            return entity:FindFirstChild("UpperTorso") or entity:FindFirstChild("Torso") or entity:FindFirstChild("HumanoidRootPart")
        end
        return entity:FindFirstChild("HumanoidRootPart")
    end

    local function getPredictedAimPos(entity, clampRange)
        local part = getAimPart(entity)
        if not part or not part:IsA("BasePart") then return nil end
        local basePos = part.Position
        local aimPos = basePos
        if S.lockOn.prediction then
            local hrp = entity:FindFirstChild("HumanoidRootPart")
            if hrp and hrp:IsA("BasePart") then
                local vel = hrp.AssemblyLinearVelocity
                local horiz = Vector3.new(vel.X, 0, vel.Z)
                if horiz.Magnitude > 140 then
                    horiz = horiz.Unit * 140
                end
                local vy = math.clamp(vel.Y, -70, 70) * 0.45
                local lead = math.clamp(tonumber(S.lockOn.predictionSec) or 0.11, 0, 0.5)
                if S.lockOn.autoPingPred then
                    lead = lead + math.clamp(getPingSeconds() * 0.65, 0, 0.18)
                end
                aimPos = basePos + Vector3.new(horiz.X, vy, horiz.Z) * lead
            end
        end
        if aimPos.Magnitude ~= aimPos.Magnitude then
            aimPos = basePos
        end
        if type(clampRange) == "number" then
            local myHRP = getHRP()
            if myHRP then
                local delta = aimPos - myHRP.Position
                local safeMax = math.max(1, clampRange - 0.15)
                if delta.Magnitude > safeMax then
                    aimPos = myHRP.Position + delta.Unit * safeMax
                end
            end
        end
        return aimPos
    end

    local function isLineOfSightClear(targetHRP)
        local cam = Workspace.CurrentCamera
        if not cam or not targetHRP then return true end
        local excludes = {}
        for _, name in ipairs({ "Entities", "Effects" }) do
            local f = Workspace:FindFirstChild(name)
            if f then table.insert(excludes, f) end
        end
        local myChar = getChar()
        if myChar then table.insert(excludes, myChar) end
        local rp = RaycastParams.new()
        rp.FilterType = Enum.RaycastFilterType.Exclude
        rp.FilterDescendantsInstances = excludes
        rp.IgnoreWater = true
        rp.RespectCanCollide = true
        local origin = cam.CFrame.Position
        local hit = Workspace:Raycast(origin, targetHRP.Position - origin, rp)
        local inst = hit and hit.Instance
        if inst and inst:IsA("BasePart") and inst.CanCollide and inst.Transparency < 0.5 then
            return false
        end
        return true
    end

    local function isValidLockCandidate(entity, maxDist, isCurrentTarget)
        if not entity or not entity.Parent then return false end
        local entitiesFolder = Workspace:FindFirstChild("Entities")
        if entitiesFolder and entity.Parent ~= entitiesFolder then return false end
        local myChar = getChar()
        if not myChar or entity == myChar or entity.Name == LocalPlayer.Name then return false end

        local myHum = getHum(myChar)
        local myHRP = getHRP(myChar)
        if not myHum or myHum.Health <= 0 or myHum:GetState() == Enum.HumanoidStateType.Dead or not myHRP then
            return false
        end

        local hum = entity:FindFirstChildOfClass("Humanoid")
        local hrp = entity:FindFirstChild("HumanoidRootPart")
        if not hum or hum.Health <= 0 or hum:GetState() == Enum.HumanoidStateType.Dead then return false end
        if not hrp or not hrp:IsA("BasePart") then return false end

        local st = entity:GetAttribute("ServerState")
        if st == "Carried" or st == "Dying" then return false end
        if S.lockOn.skipDowned and (st == "Unconscious" or st == "KnockedDown") then
            return false
        end

        if ConcealmentMod and type(ConcealmentMod.IsConcealedFrom) == "function" then
            local okC, concealed = pcall(ConcealmentMod.IsConcealedFrom, entity, LocalPlayer)
            if okC and concealed then return false end
        end
        if InitiationMod and type(InitiationMod.IsForeignNpc) == "function" then
            local okF, foreign = pcall(InitiationMod.IsForeignNpc, LocalPlayer, entity)
            if okF and foreign then return false end
        else
            local privOwner = entity:GetAttribute("QuestPrivateOwnerId")
            if privOwner ~= nil and privOwner ~= LocalPlayer.UserId then return false end
        end

        local plr = Players:GetPlayerFromCharacter(entity)
        local isBoss = entity:GetAttribute("BossFatigueMax") ~= nil
            or entity:GetAttribute("BossBarOpen") == true
            or entity:GetAttribute("BossShares") ~= nil

        local mode = S.lockOn.targetMode
        if mode == "Players Only" and not plr then return false end
        if mode == "Mobs Only" and plr then return false end
        if mode == "Bosses Only" and (plr or not isBoss) then return false end

        if plr then
            if S.lockOn.ignoreFriends and isPlayerFriendCached(plr) then
                return false
            end
            if S.lockOn.skipSameFaction then
                local myFac = LocalPlayer:GetAttribute("Faction")
                local otherFac = plr:GetAttribute("Faction")
                if myFac and otherFac and myFac == otherFac then
                    return false
                end
            end
        elseif S.lockOn.skipSameFaction and S._faction and type(S._faction.shouldSkipMob) == "function" then
            if S._faction.shouldSkipMob(entity, false) then
                return false
            end
        end

        local limit = tonumber(maxDist) or tonumber(S.lockOn.maxRange) or 250
        if isCurrentTarget then
            limit = limit + 15
        end
        if (hrp.Position - myHRP.Position).Magnitude > limit then
            return false
        end

        if S.lockOn.wallCheck and not isCurrentTarget then
            if not isLineOfSightClear(hrp) then
                return false
            end
        end

        return true
    end

    local function getAimRefScreenPoint()
        local cam = Workspace.CurrentCamera
        if not cam then return Vector2.new(0, 0) end
        if UserInputService.MouseBehavior == Enum.MouseBehavior.LockCenter then
            return cam.ViewportSize * 0.5
        end
        return UserInputService:GetMouseLocation()
    end

    local function shouldYieldControl()
        if S.farm.enabled or S.farm.autoBoss or S.islandBoss.enabled
            or S.story.enabled or S.ship.enabled or S.outpost.enabled
            or S.world.autoHopLoot or S.haki.autoConqFarm or S.movement.flyEnabled then
            return true
        end
        if S._parryEngine and S._parryEngine.faceLockActive then
            return true
        end
        local char = getChar()
        local hum = getHum(char)
        local hrp = getHRP(char)
        if not char or not hum or not hrp or hum.Health <= 0 then return true end
        if hrp.Anchored or hum.SeatPart or hum.PlatformStand then return true end
        local hState = hum:GetState()
        if hState == Enum.HumanoidStateType.Swimming or hState == Enum.HumanoidStateType.Climbing or hState == Enum.HumanoidStateType.Dead then
            return true
        end
        local st = char:GetAttribute("ServerState")
        if st == "Unconscious" or st == "KnockedDown" or st == "Carried" or st == "Dying" then
            return true
        end
        return false
    end

    local function updateStatusLabel()
        local txt
        if not S.lockOn.enabled then
            txt = "Lock-On: Unlocked"
        elseif currentTarget and currentTarget.Parent then
            local hrp = currentTarget:FindFirstChild("HumanoidRootPart")
            local myHRP = getHRP()
            local dist = (hrp and myHRP) and math.floor((hrp.Position - myHRP.Position).Magnitude + 0.5) or 0
            local disp = currentTarget:GetAttribute("IngameName") or currentTarget.Name
            txt = string.format("Locked: %s (%dm)", tostring(disp), dist)
        else
            txt = "Lock-On: Searching..."
        end
        S.lockOn.status = txt
        if S._factionUI and S._factionUI.lockOnStatus then
            pcall(function() S._factionUI.lockOnStatus:SetText(txt) end)
        end
    end

    local function ensureVisuals()
        local parent = getVisualParent()
        local accent = getAccentColor()
        if not lockHighlight or not lockHighlight.Parent then
            lockHighlight = Instance.new("Highlight")
            lockHighlight.Name = "BeverlyLockHighlight"
            lockHighlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
            lockHighlight.FillColor = accent
            lockHighlight.OutlineColor = Color3.new(1, 1, 1)
            lockHighlight.FillTransparency = 0.72
            lockHighlight.OutlineTransparency = 0.1
            lockHighlight.Enabled = false
            lockHighlight.Parent = parent
        end
        if not lockBillboard or not lockBillboard.Parent then
            lockBillboard = Instance.new("BillboardGui")
            lockBillboard.Name = "BeverlyLockBillboard"
            lockBillboard.AlwaysOnTop = true
            lockBillboard.Size = UDim2.fromOffset(170, 44)
            lockBillboard.StudsOffset = Vector3.new(0, 3.8, 0)
            lockBillboard.LightInfluence = 0
            lockBillboard.ResetOnSpawn = false
            lockBillboard.Enabled = false

            local frame = Instance.new("Frame")
            frame.Name = "Box"
            frame.Size = UDim2.fromScale(1, 1)
            frame.BackgroundColor3 = Color3.fromRGB(16, 16, 20)
            frame.BackgroundTransparency = 0.28
            frame.BorderSizePixel = 0
            frame.Parent = lockBillboard

            local corner = Instance.new("UICorner")
            corner.CornerRadius = UDim.new(0, 5)
            corner.Parent = frame

            local stroke = Instance.new("UIStroke")
            stroke.Name = "AccentStroke"
            stroke.Color = accent
            stroke.Thickness = 1.4
            stroke.Parent = frame

            lockTitleLbl = Instance.new("TextLabel")
            lockTitleLbl.Size = UDim2.new(1, -8, 0, 20)
            lockTitleLbl.Position = UDim2.fromOffset(4, 2)
            lockTitleLbl.BackgroundTransparency = 1
            lockTitleLbl.Font = Enum.Font.GothamBold
            lockTitleLbl.TextSize = 12
            lockTitleLbl.TextColor3 = Color3.new(1, 1, 1)
            lockTitleLbl.TextStrokeTransparency = 0.4
            lockTitleLbl.TextTruncate = Enum.TextTruncate.AtEnd
            lockTitleLbl.Parent = frame

            lockSubLbl = Instance.new("TextLabel")
            lockSubLbl.Size = UDim2.new(1, -8, 0, 18)
            lockSubLbl.Position = UDim2.fromOffset(4, 22)
            lockSubLbl.BackgroundTransparency = 1
            lockSubLbl.Font = Enum.Font.GothamMedium
            lockSubLbl.TextSize = 11
            lockSubLbl.TextColor3 = accent
            lockSubLbl.TextStrokeTransparency = 0.4
            lockSubLbl.Parent = frame

            lockBillboard.Parent = parent
        end
        if hasDrawing then
            if not fovCircle then
                local ok, c = pcall(Drawing.new, "Circle")
                if ok and c then
                    c.Visible = false
                    c.Filled = false
                    c.Thickness = 1.4
                    c.NumSides = 64
                    c.Transparency = 0.75
                    c.Color = accent
                    fovCircle = c
                end
            end
            if not tracerLine then
                local ok, l = pcall(Drawing.new, "Line")
                if ok and l then
                    l.Visible = false
                    l.Thickness = 1.5
                    l.Transparency = 0.85
                    l.Color = accent
                    tracerLine = l
                end
            end
        end
    end

    local function hideVisuals()
        if lockHighlight then
            lockHighlight.Enabled = false
            lockHighlight.Adornee = nil
        end
        if lockBillboard then
            lockBillboard.Enabled = false
            lockBillboard.Adornee = nil
        end
        if tracerLine then tracerLine.Visible = false end
        if fovCircle then
            fovCircle.Visible = S.live and not S.unloading and S.lockOn.showFovCircle and S.lockOn.useFov
            if fovCircle.Visible then
                fovCircle.Position = getAimRefScreenPoint()
                fovCircle.Radius = tonumber(S.lockOn.fovRadius) or 240
                fovCircle.Color = getAccentColor()
            end
        end
    end

    function S._lockOn.destroyVisuals()
        if lockHighlight then pcall(function() lockHighlight:Destroy() end) lockHighlight = nil end
        if lockBillboard then pcall(function() lockBillboard:Destroy() end) lockBillboard = nil end
        lockTitleLbl = nil
        lockSubLbl = nil
        if fovCircle then pcall(function() fovCircle:Remove() end) fovCircle = nil end
        if tracerLine then pcall(function() tracerLine:Remove() end) tracerLine = nil end
    end

    function S._lockOn.refreshTheme()
        local accent = getAccentColor()
        if lockHighlight then lockHighlight.FillColor = accent end
        if lockBillboard then
            local box = lockBillboard:FindFirstChild("Box")
            local stroke = box and box:FindFirstChild("AccentStroke")
            if stroke then stroke.Color = accent end
        end
        if lockSubLbl then lockSubLbl.TextColor3 = accent end
        if fovCircle then fovCircle.Color = accent end
        if tracerLine then tracerLine.Color = accent end
    end

    local function updateVisuals()
        if not S.live or S.unloading then
            hideVisuals()
            return
        end
        ensureVisuals()
        local accent = getAccentColor()

        if fovCircle then
            local showFov = S.lockOn.showFovCircle and S.lockOn.useFov
            fovCircle.Visible = showFov
            if showFov then
                fovCircle.Position = getAimRefScreenPoint()
                fovCircle.Radius = tonumber(S.lockOn.fovRadius) or 240
                fovCircle.Color = accent
            end
        end

        if not S.lockOn.enabled or not currentTarget or not currentTarget.Parent then
            if lockHighlight then lockHighlight.Enabled = false; lockHighlight.Adornee = nil end
            if lockBillboard then lockBillboard.Enabled = false; lockBillboard.Adornee = nil end
            if tracerLine then tracerLine.Visible = false end
            return
        end

        if lockHighlight then
            lockHighlight.Adornee = currentTarget
            lockHighlight.FillColor = accent
            lockHighlight.Enabled = S.lockOn.showHighlight == true
        end

        local hrp = currentTarget:FindFirstChild("HumanoidRootPart")
        local hum = currentTarget:FindFirstChildOfClass("Humanoid")
        if lockBillboard and hrp then
            lockBillboard.Adornee = hrp
            lockBillboard.Enabled = S.lockOn.showBillboard == true
            if lockBillboard.Enabled and lockTitleLbl and lockSubLbl then
                local disp = currentTarget:GetAttribute("IngameName") or currentTarget.Name
                local myHRP = getHRP()
                local dist = myHRP and math.floor((hrp.Position - myHRP.Position).Magnitude + 0.5) or 0
                local hpPct = (hum and hum.MaxHealth > 0) and math.floor((hum.Health / hum.MaxHealth) * 100 + 0.5) or 0
                local posVal = tonumber(currentTarget:GetAttribute("Posture"))
                local posMax = tonumber(currentTarget:GetAttribute("PostureMax"))
                lockTitleLbl.Text = string.format("%s  [%dm]", tostring(disp), dist)
                if posVal and posMax and posMax > 0 then
                    lockSubLbl.Text = string.format("HP %d%% | Pos %d%%", hpPct, math.floor((posVal / posMax) * 100 + 0.5))
                else
                    lockSubLbl.Text = string.format("HP %d%%", hpPct)
                end
            end
        end

        if tracerLine then
            local cam = Workspace.CurrentCamera
            local part = getAimPart(currentTarget)
            if S.lockOn.showTracer and cam and part then
                local vp, onScreen = cam:WorldToViewportPoint(part.Position)
                if onScreen and vp.Z > 0 then
                    tracerLine.From = getAimRefScreenPoint()
                    tracerLine.To = Vector2.new(vp.X, vp.Y)
                    tracerLine.Color = accent
                    tracerLine.Visible = true
                else
                    tracerLine.Visible = false
                end
            else
                tracerLine.Visible = false
            end
        end
    end

    local function collectCandidates()
        local entities = Workspace:FindFirstChild("Entities")
        local cam = Workspace.CurrentCamera
        local myHRP = getHRP()
        if not entities or not cam or not myHRP then return {} end

        local refPt = getAimRefScreenPoint()
        local fovR = tonumber(S.lockOn.fovRadius) or 240
        local list = {}

        for _, ent in ipairs(entities:GetChildren()) do
            if ent:IsA("Model") and isValidLockCandidate(ent, S.lockOn.maxRange, false) then
                local hrp = ent:FindFirstChild("HumanoidRootPart")
                local hum = ent:FindFirstChildOfClass("Humanoid")
                local part = getAimPart(ent) or hrp
                if hrp and hum and part then
                    local vp, onScreen = cam:WorldToViewportPoint(part.Position)
                    local sDist = (Vector2.new(vp.X, vp.Y) - refPt).Magnitude
                    local wDist = (hrp.Position - myHRP.Position).Magnitude
                    local passFov = (not S.lockOn.useFov) or (onScreen and vp.Z > 0 and sDist <= fovR)
                    if passFov then
                        table.insert(list, {
                            entity = ent,
                            screenX = vp.X,
                            onScreen = onScreen and vp.Z > 0,
                            screenDist = sDist,
                            worldDist = wDist,
                            health = hum.Health,
                        })
                    end
                end
            end
        end
        return list
    end

    local function acquireBestTarget(excludeEntity)
        local list = collectCandidates()
        local best, bestScore = nil, math.huge
        local prio = S.lockOn.priority

        for _, item in ipairs(list) do
            if item.entity ~= excludeEntity then
                local score
                if prio == "Nearest Distance" then
                    score = item.worldDist
                elseif prio == "Lowest HP" then
                    score = item.health + item.worldDist * 0.25
                else
                    if not item.onScreen then
                        score = 1e6 + item.worldDist
                    else
                        score = item.screenDist + item.worldDist * 0.35
                    end
                end
                if score < bestScore then
                    bestScore = score
                    best = item.entity
                end
            end
        end
        currentTarget = best
        updateStatusLabel()
        updateVisuals()
        return best
    end

    function S._lockOn.cycle(dir)
        local list = collectCandidates()
        if #list == 0 then
            if S.library then pcall(function() S.library:Notify("Lock-On: No target in range", 1.8) end) end
            return nil
        end
        table.sort(list, function(a, b) return a.screenX < b.screenX end)
        local idx = nil
        for i, item in ipairs(list) do
            if item.entity == currentTarget then
                idx = i
                break
            end
        end
        local step = dir or 1
        local nextItem
        if idx then
            nextItem = list[(idx - 1 + step) % #list + 1]
        else
            nextItem = (step >= 0) and list[1] or list[#list]
        end
        currentTarget = nextItem and nextItem.entity or nil
        if currentTarget and not S.lockOn.enabled then
            if S.library and S.library.Toggles and S.library.Toggles.FBLockOn then
                pcall(function() S.library.Toggles.FBLockOn:SetValue(true) end)
            else
                S.lockOn.enabled = true
            end
        end
        updateStatusLabel()
        updateVisuals()
        return currentTarget
    end

    function S._lockOn.getTarget()
        if S.lockOn.enabled and currentTarget and isValidLockCandidate(currentTarget, S.lockOn.maxRange, true) then
            return currentTarget
        end
        return nil
    end

    function S._lockOn.clear()
        currentTarget = nil
        updateStatusLabel()
        hideVisuals()
    end

    local function syncCameraControllerTransform(cam)
        if not cameraModuleCache then
            pcall(function()
                local ps = LocalPlayer:FindFirstChild("PlayerScripts")
                local pm = ps and ps:FindFirstChild("PlayerModule")
                if pm and pm:IsA("ModuleScript") then
                    cameraModuleCache = require(pm):GetCameras()
                end
            end)
        end
        local ctrl = cameraModuleCache and cameraModuleCache.activeCameraController
        if ctrl and ctrl.lastCameraTransform then
            ctrl.lastCameraTransform = cam.CFrame
        end
    end

    local function bindLoops()
        if not camBound then
            camBound = true
            pcall(function() RunService:UnbindFromRenderStep(LOCK_CAM_BIND) end)
            RunService:BindToRenderStep(LOCK_CAM_BIND, Enum.RenderPriority.Camera.Value + 2, function(dt)
                if not S.live or S.unloading or E.FourBluesLoadEpoch ~= loadEpoch then
                    S._lockOn.unbindLoops()
                    return
                end
                if not S.lockOn.enabled then
                    updateVisuals()
                    return
                end

                if currentTarget and not isValidLockCandidate(currentTarget, S.lockOn.maxRange, true) then
                    local lost = S.lockOn.onTargetLost
                    if lost == "Switch Next" then
                        acquireBestTarget(currentTarget)
                    elseif lost == "Unlock" then
                        currentTarget = nil
                        S.lockOn.enabled = false
                        if S.library and S.library.Toggles and S.library.Toggles.FBLockOn then
                            pcall(function() S.library.Toggles.FBLockOn:SetValue(false) end)
                        end
                        updateStatusLabel()
                        updateVisuals()
                        return
                    else
                        currentTarget = nil
                    end
                end

                if not currentTarget then
                    acquireBestTarget(nil)
                end

                if currentTarget and S.lockOn.cameraLock and not shouldYieldControl() then
                    local cam = Workspace.CurrentCamera
                    if cam and cam.CameraType == Enum.CameraType.Custom then
                        local aimPos = getPredictedAimPos(currentTarget, nil)
                        if aimPos then
                            local lookPos = aimPos + Vector3.new(0, tonumber(S.lockOn.camHeightOffset) or 0.4, 0)
                            local camPos = cam.CFrame.Position
                            if (lookPos - camPos).Magnitude > 0.5 then
                                local desiredCF = CFrame.lookAt(camPos, lookPos)
                                local smoothVal = tonumber(S.lockOn.camSmooth) or 42
                                local alpha = 1
                                if smoothVal < 99 then
                                    local rate = 0.12 + (math.clamp(smoothVal, 1, 99) / 100) * 32
                                    alpha = 1 - math.exp(-rate * math.clamp(dt, 1 / 240, 0.1))
                                end
                                cam.CFrame = cam.CFrame:Lerp(desiredCF, alpha)
                                syncCameraControllerTransform(cam)
                            end
                        end
                    end
                end

                updateVisuals()
            end)
        end

        if not faceBound then
            faceBound = true
            pcall(function() RunService:UnbindFromRenderStep(LOCK_FACE_BIND) end)
            RunService:BindToRenderStep(LOCK_FACE_BIND, Enum.RenderPriority.Character.Value + 4, function()
                if not S.live or S.unloading or E.FourBluesLoadEpoch ~= loadEpoch then return end
                if not S.lockOn.enabled or not S.lockOn.faceTarget or not currentTarget then return end
                if shouldYieldControl() then return end
                if not isValidLockCandidate(currentTarget, S.lockOn.maxRange, true) then return end

                local hrp = getHRP()
                local aimPos = getPredictedAimPos(currentTarget, nil)
                if not hrp or not aimPos then return end
                local flat = Vector3.new(aimPos.X, hrp.Position.Y, aimPos.Z)
                if (flat - hrp.Position).Magnitude > 0.45 then
                    hrp.CFrame = CFrame.lookAt(hrp.Position, flat)
                end
            end)
        end
    end

    function S._lockOn.unbindLoops()
        if camBound then
            camBound = false
            pcall(function() RunService:UnbindFromRenderStep(LOCK_CAM_BIND) end)
        end
        if faceBound then
            faceBound = false
            pcall(function() RunService:UnbindFromRenderStep(LOCK_FACE_BIND) end)
        end
    end

    local function hookRequestCFrame()
        if type(getcallbackvalue) ~= "function" then return end
        local reqCF = Remotes and Remotes:FindFirstChild("RequestCFrame")
        if not reqCF or not reqCF:IsA("RemoteFunction") then return end
        local ok, curCb = pcall(getcallbackvalue, reqCF, "OnClientInvoke")
        if not ok or type(curCb) ~= "function" or curCb == wrappedReqCF then return end

        local origCb = curCb
        S.hookedLockOn = S.hookedLockOn or {}
        S.hookedLockOn.reqCFRemote = reqCF
        S.hookedLockOn.origReqCF = origCb

        wrappedReqCF = function(...)
            local buf = origCb(...)
            if typeof(buf) == "buffer" and buffer.len(buf) >= 18
                and S.live and not S.unloading
                and S.lockOn.enabled and S.lockOn.skillAim and S.lockOn.silentPitch
                and currentTarget and not shouldYieldControl()
                and isValidLockCandidate(currentTarget, S.lockOn.maxRange, true) then
                local px = buffer.readf32(buf, 0)
                local py = buffer.readf32(buf, 4)
                local pz = buffer.readf32(buf, 8)
                local aimPos = getPredictedAimPos(currentTarget, nil)
                if aimPos then
                    local dir = aimPos - Vector3.new(px, py, pz)
                    if dir.Magnitude > 0.5 and dir.Magnitude <= (tonumber(S.lockOn.maxRange) or 250) + 25 then
                        local u = dir.Unit
                        buffer.writei16(buf, 12, math.clamp(math.round(u.X * 10000), -10000, 10000))
                        buffer.writei16(buf, 14, math.clamp(math.round(u.Y * 10000), -10000, 10000))
                        buffer.writei16(buf, 16, math.clamp(math.round(u.Z * 10000), -10000, 10000))
                    end
                end
            end
            return buf
        end
        S.hookedLockOn.wrappedReqCF = wrappedReqCF
        reqCF.OnClientInvoke = wrappedReqCF
    end

    local function installLockOnHooks()
        if S.hookedLockOn and S.hookedLockOn.installed then
            hookRequestCFrame()
            return
        end
        local rec = { installed = true }
        S.hookedLockOn = rec

        if MouseMod and type(MouseMod.GetTargetFromMouse) == "function" then
            rec.mouseMod = MouseMod
            rec.origGetTarget = MouseMod.GetTargetFromMouse
            MouseMod.GetTargetFromMouse = function(range, screenRadius, groundCheck, forceCentre)
                if S.live and not S.unloading and S.lockOn.enabled and S.lockOn.skillAim and currentTarget then
                    if isValidLockCandidate(currentTarget, nil, true) then
                        local myHRP = getHRP()
                        local tHRP = currentTarget:FindFirstChild("HumanoidRootPart")
                        local maxR = tonumber(range) or 500
                        if myHRP and tHRP and (tHRP.Position - myHRP.Position).Magnitude <= (maxR - 0.15) then
                            if not groundCheck then
                                return currentTarget
                            end
                            local rp = RaycastParams.new()
                            rp.FilterType = Enum.RaycastFilterType.Exclude
                            rp.FilterDescendantsInstances = { currentTarget, getChar() }
                            if not Workspace:Raycast(tHRP.Position, Vector3.new(0, -3.5, 0), rp) then
                                return currentTarget
                            end
                        end
                    end
                end
                return rec.origGetTarget(range, screenRadius, groundCheck, forceCentre)
            end
        end

        if MouseMod and type(MouseMod.GetMousePosition) == "function" then
            rec.mouseMod = MouseMod
            rec.origGetMousePos = MouseMod.GetMousePosition
            MouseMod.GetMousePosition = function(range, ignoreLock, useCamera)
                if S.live and not S.unloading and S.lockOn.enabled and S.lockOn.skillAim and not ignoreLock and currentTarget then
                    if isValidLockCandidate(currentTarget, nil, true) then
                        local maxR = tonumber(range) or 1000
                        local myHRP = getHRP()
                        local tHRP = currentTarget:FindFirstChild("HumanoidRootPart")
                        if myHRP and tHRP and (tHRP.Position - myHRP.Position).Magnitude <= maxR then
                            local pos = getPredictedAimPos(currentTarget, maxR)
                            if pos then return pos end
                        end
                    end
                end
                return rec.origGetMousePos(range, ignoreLock, useCamera)
            end
        end

        if TargetLockMod and type(TargetLockMod.GetTarget) == "function" then
            rec.tlMod = TargetLockMod
            rec.origTLGetTarget = TargetLockMod.GetTarget
            rec.origTLIsLocked = TargetLockMod.IsLocked
            TargetLockMod.GetTarget = function()
                if S.live and not S.unloading and S.lockOn.enabled and S.lockOn.skillAim and currentTarget then
                    if isValidLockCandidate(currentTarget, nil, true) then
                        return currentTarget
                    end
                end
                return rec.origTLGetTarget()
            end
            if type(rec.origTLIsLocked) == "function" then
                TargetLockMod.IsLocked = function()
                    if S.live and not S.unloading and S.lockOn.enabled and S.lockOn.skillAim and currentTarget then
                        if isValidLockCandidate(currentTarget, nil, true) then
                            return true
                        end
                    end
                    return rec.origTLIsLocked()
                end
            end
        end

        hookRequestCFrame()
        addConn(LocalPlayer.CharacterAdded:Connect(function()
            task.delay(1.2, function()
                if S.live and not S.unloading then
                    hookRequestCFrame()
                end
            end)
        end))
    end

    function S._lockOn.restoreHooks()
        local rec = S.hookedLockOn
        if not rec then return end
        if rec.mouseMod then
            if type(rec.origGetTarget) == "function" then
                pcall(function() rec.mouseMod.GetTargetFromMouse = rec.origGetTarget end)
            end
            if type(rec.origGetMousePos) == "function" then
                pcall(function() rec.mouseMod.GetMousePosition = rec.origGetMousePos end)
            end
        end
        if rec.tlMod then
            if type(rec.origTLGetTarget) == "function" then
                pcall(function() rec.tlMod.GetTarget = rec.origTLGetTarget end)
            end
            if type(rec.origTLIsLocked) == "function" then
                pcall(function() rec.tlMod.IsLocked = rec.origTLIsLocked end)
            end
        end
        if rec.reqCFRemote and rec.origReqCF and rec.wrappedReqCF and type(getcallbackvalue) == "function" then
            pcall(function()
                if getcallbackvalue(rec.reqCFRemote, "OnClientInvoke") == rec.wrappedReqCF then
                    rec.reqCFRemote.OnClientInvoke = rec.origReqCF
                end
            end)
        end
        S.hookedLockOn = nil
    end

    function S._lockOn.setEnabled(v)
        S.lockOn.enabled = (v == true)
        if S.lockOn.enabled then
            installLockOnHooks()
            bindLoops()
            acquireBestTarget(nil)
        else
            currentTarget = nil
            updateStatusLabel()
            hideVisuals()
        end
    end

    function S._lockOn.revalidate()
        if S.lockOn.enabled and currentTarget and not isValidLockCandidate(currentTarget, S.lockOn.maxRange, true) then
            acquireBestTarget(nil)
        else
            updateStatusLabel()
            updateVisuals()
        end
    end

    function S._lockOn.updateVisuals()
        updateVisuals()
    end

    function S._lockOn.updateStatus()
        updateStatusLabel()
    end

    function S._lockOn.shutdown()
        S.lockOn.enabled = false
        currentTarget = nil
        S._lockOn.unbindLoops()
        S._lockOn.destroyVisuals()
        S._lockOn.restoreHooks()
    end

    API.LockOn = S._lockOn
    installLockOnHooks()
    bindLoops()
end

-- ============================================================================
-- AUTO HAKI & AUTO STATS
-- ============================================================================
spawnLoop("HakiAndStats", function()
    local sd = getServerData()
    local char = getChar()
    local inv = ClientData and ClientData.Inventory
    local now = os.clock()

    if char and inv and char:GetAttribute("ServerState") == "Idle" then
        if S.haki.autoBuso and (now - S.haki.lastBusoAt >= 3.0) then
            local hasBuso = inv.GetItem and inv:GetItem("Hardening")
            local isActive = char:GetAttribute("ArmamentActive") or char:GetAttribute("BusoActive") or char:GetAttribute("HardeningActive")
            if hasBuso and not isActive then
                S.haki.lastBusoAt = now
                fireCharRemote("Buso", "1")
            end
        end

        if S.haki.autoKen and (now - S.haki.lastKenAt >= 3.0) then
            local hasKen = inv.GetItem and inv:GetItem("Presence Sense")
            local isActive = char:GetAttribute("ObservationSenseTier") ~= nil
            if hasKen and not isActive then
                S.haki.lastKenAt = now
                fireCharRemote("Ken")
            end
        end

        if S.haki.autoConqueror and not S.haki.autoConqFarm and (now - S.haki.lastConqAt >= 20.5) then
            local hasConq = inv.GetItem and inv:GetItem("Spirit Domination")
            if hasConq then
                S.haki.lastConqAt = now
                local holdSec = math.clamp(tonumber(S.haki.conqChargeSec) or 1.5, 0.3, 4.0)
                fireCharRemote("Conqueror", "Cast", false)
                task.delay(holdSec, function()
                    if S.live and not S.unloading then
                        fireCharRemote("Conqueror", "Release")
                    end
                end)
            end
        end
    end

    if S.haki.autoStats and (tonumber(sd.SP) or 0) > 0 then
        local sp = math.floor(tonumber(sd.SP) or 0)
        local stat = S.haki.statTarget or "Strength"
        local req = Remotes:FindFirstChild("RequestStatIncrement")
        if req and sp > 0 then
            pcall(function()
                req:FireServer({ [stat] = math.min(sp, 5) })
            end)
        end
    end

    task.wait(math.max(0.5, S.haki.statInterval or 1.0))
end)

-- ============================================================================
-- AUTO CONQUEROR MOB FARM v3 (BEHIND-MOB 1-HIT AGGRO PULL -> ABOVE +8 STUDS -> 1.5s CHARGE)
-- ============================================================================
S._conqFarm = {}
do
    local targetPos = nil       -- desired world Vector3 for HRP
    local targetLookPos = nil   -- optional Vector3 to face horizontally (used during behind-mob 1-hit pull)
    local glideSpeed = 155      -- current smooth glide speed (studs/s)
    local hoverPad = nil        -- invisible client-side solid sky pad so char stands cleanly upright
    local isCharging = false
    local wasActive = false
    local pokedAt = {}          -- [mobModel] = os.clock() to avoid ping-ponging on 1 mob
    local gatherScanRadius = 520
    local clusterMaxDist = 240
    local packedRadiusXZ = 24
    local packedMaxDY = 20

    local function setConqStatus(msg)
        S.haki.conqFarmStatus = msg
        if S._factionUI and S._factionUI.conqFarmStatus then
            pcall(function() S._factionUI.conqFarmStatus:SetText("Conq Farm: " .. msg) end)
        end
    end

    local function destroyHoverPad()
        if hoverPad then
            pcall(function() hoverPad:Destroy() end)
            hoverPad = nil
        end
    end

    local function ensureHoverPad(pos)
        if not hoverPad or not hoverPad.Parent then
            destroyHoverPad()
            local p = Instance.new("Part")
            p.Name = "BeverlyConqHoverPad"
            p.Size = Vector3.new(10, 1, 10)
            p.Anchored = true
            p.CanCollide = true
            p.CanTouch = false
            p.CanQuery = false
            p.Transparency = 1
            p.Parent = Workspace
            hoverPad = p
        end
        hoverPad.CFrame = CFrame.new(pos.X, pos.Y - 3.35, pos.Z)
    end

    local function releaseConqHoldSafely()
        if isCharging then
            isCharging = false
            pcall(function() fireCharRemote("Conqueror", "Release") end)
        end
        targetPos = nil
        targetLookPos = nil
        destroyHoverPad()
        table.clear(pokedAt)
        local char = getChar()
        local hrp = getHRP(char)
        if hrp then
            hrp.AssemblyLinearVelocity = Vector3.zero
            hrp.AssemblyAngularVelocity = Vector3.zero
        end
    end

    local function horizDist(a, b)
        local dx = a.X - b.X
        local dz = a.Z - b.Z
        return math.sqrt(dx * dx + dz * dz)
    end

    local function getBehindMobPos(mobModel, backDist)
        local mhrp = mobModel and mobModel:FindFirstChild("HumanoidRootPart")
        if mhrp and mhrp:IsA("BasePart") then
            local lv = mhrp.CFrame.LookVector
            local flat = Vector3.new(lv.X, 0, lv.Z)
            local dir = (flat.Magnitude > 0.05) and flat.Unit or Vector3.new(0, 0, -1)
            return mhrp.Position - dir * (backDist or 4.5), mhrp.Position
        end
        local mp = getModelPosition(mobModel)
        if mp then
            return mp + Vector3.new(0, 0, backDist or 4.5), mp
        end
        return nil, nil
    end

    local function collectNearbyMobs(myPos)
        local ent = Workspace:FindFirstChild("Entities")
        if not ent then return {} end
        local list = {}
        for _, m in ipairs(ent:GetChildren()) do
            if isMobEntity(m) and isEntityAlive(m) and not isBossEntity(m) then
                local pos = getModelPosition(m)
                if pos then
                    local d = (pos - myPos).Magnitude
                    if d <= gatherScanRadius and math.abs(pos.Y - myPos.Y) <= 160 then
                        local st = tostring(m:GetAttribute("ServerState") or "Idle")
                        table.insert(list, {
                            model = m,
                            pos = pos,
                            dist = d,
                            hdist = horizDist(pos, myPos),
                            state = st,
                            aggro = (st ~= "Idle" and st ~= "Resting"),
                        })
                    end
                end
            end
        end
        table.sort(list, function(a, b) return a.dist < b.dist end)
        return list
    end

    local function getPackedAround(mobs, centerPos)
        local packed = {}
        local sumX, sumZ, maxY = 0, 0, -math.huge
        for _, item in ipairs(mobs) do
            if item.model and item.model.Parent and isEntityAlive(item.model) then
                local p = getModelPosition(item.model)
                if p then
                    item.pos = p
                    if horizDist(p, centerPos) <= packedRadiusXZ and math.abs(p.Y - centerPos.Y) <= packedMaxDY then
                        table.insert(packed, item)
                        sumX = sumX + p.X
                        sumZ = sumZ + p.Z
                        if p.Y > maxY then maxY = p.Y end
                    end
                end
            end
        end
        local n = #packed
        if n > 0 then
            return packed, Vector3.new(sumX / n, maxY, sumZ / n)
        end
        return packed, centerPos
    end

    local function pickBestCluster(mobs, minMobs)
        if #mobs < minMobs then return nil, {} end
        local bestAnchor, bestGroup = nil, nil
        for _, cand in ipairs(mobs) do
            local grp = {}
            for _, other in ipairs(mobs) do
                if horizDist(other.pos, cand.pos) <= clusterMaxDist and math.abs(other.pos.Y - cand.pos.Y) <= 80 then
                    table.insert(grp, other)
                end
            end
            if #grp >= minMobs then
                if not bestGroup or #grp > #bestGroup or (#grp == #bestGroup and cand.dist < bestAnchor.dist) then
                    bestAnchor = cand
                    bestGroup = grp
                end
            end
        end
        if not bestAnchor then return nil, {} end
        table.sort(bestGroup, function(a, b)
            return horizDist(a.pos, bestAnchor.pos) < horizDist(b.pos, bestAnchor.pos)
        end)
        return bestAnchor, bestGroup
    end

    -- Smooth upright glide & stable anti-jitter hover (faces mob during behind-pull, upright at +8 studs for Conq)
    addConn(RunService.Heartbeat:Connect(function(dt)
        if not S.live or S.unloading or E.FourBluesLoadEpoch ~= loadEpoch then return end
        if S.haki.autoConqFarm and targetPos then
            local char = getChar()
            local hrp = getHRP(char)
            if hrp then
                local cur = hrp.Position
                local delta = targetPos - cur
                local dist = delta.Magnitude
                local step = math.min(dist, math.max(25, glideSpeed) * math.clamp(dt, 0.005, 0.05))
                local nextPos = (dist <= 0.35 or dist > 260) and targetPos or (cur + delta.Unit * step)
                ensureHoverPad(nextPos)
                local rotCF
                if targetLookPos then
                    local aim = Vector3.new(targetLookPos.X - nextPos.X, 0, targetLookPos.Z - nextPos.Z)
                    rotCF = (aim.Magnitude > 0.05) and CFrame.lookAt(Vector3.zero, aim.Unit) or CFrame.identity
                else
                    local lv = hrp.CFrame.LookVector
                    local flatLook = Vector3.new(lv.X, 0, lv.Z)
                    rotCF = (flatLook.Magnitude > 0.05) and CFrame.lookAt(Vector3.zero, flatLook.Unit) or CFrame.identity
                end
                hrp.AssemblyLinearVelocity = Vector3.zero
                hrp.AssemblyAngularVelocity = Vector3.zero
                hrp.CFrame = CFrame.new(nextPos) * rotCF
            end
        elseif hoverPad then
            destroyHoverPad()
        end
    end))

    local function glideTo(destPos, speed, maxSec, stopCheckFn)
        glideSpeed = speed or 155
        targetPos = destPos
        local deadline = os.clock() + (maxSec or 2.5)
        while os.clock() < deadline and S.haki.autoConqFarm and S.live and not S.unloading do
            if stopCheckFn and stopCheckFn() then return true end
            local hrp = getHRP()
            if not hrp then return false end
            if (hrp.Position - destPos).Magnitude <= 2.4 then
                return true
            end
            task.wait(0.05)
        end
        return false
    end

    local function pullMobFromBehind(char, mobModel, hoverH)
        if not (mobModel and mobModel.Parent and isEntityAlive(mobModel)) then return false end
        local mHum = mobModel:FindFirstChildOfClass("Humanoid")
        local startHP = mHum and mHum.Health or 0
        if S._ensureWeaponEquipped then pcall(S._ensureWeaponEquipped, char) end

        -- Glide behind mob's back (4.5 studs behind, facing mob) and land 1 clean M1 hit to guarantee aggro
        local behindP, mobP = getBehindMobPos(mobModel, 4.5)
        if not behindP then return false end
        targetLookPos = mobP
        glideTo(behindP, 185, 2.0)

        local hitConfirmed = false
        for attempt = 1, 2 do
            if not (S.haki.autoConqFarm and S.live and not S.unloading and mobModel.Parent and isEntityAlive(mobModel)) then
                break
            end
            local bP, mP = getBehindMobPos(mobModel, 4.2)
            if not bP then break end
            targetPos = bP
            targetLookPos = mP
            glideSpeed = 185
            task.wait(0.06)
            if S._fastM1 and S._fastM1.firePulse then
                S._fastM1.firePulse(char, 0.04)
            else
                fireCharRemote("Attack", true, false, false, nil, false, nil, nil)
                task.delay(0.02, function() fireCharRemote("Attack", false) end)
            end
            -- Stay glued behind mob's back while M1 connects, confirm via HP drop or state leaving Idle
            local checkUntil = os.clock() + 0.42
            while os.clock() < checkUntil and S.haki.autoConqFarm and S.live and not S.unloading do
                local b2, m2 = getBehindMobPos(mobModel, 4.2)
                if b2 then
                    targetPos = b2
                    targetLookPos = m2
                end
                local curHP = mHum and mHum.Health or startHP
                local st = tostring(mobModel:GetAttribute("ServerState") or "Idle")
                if (startHP > 0 and curHP < startHP - 0.5) or (st ~= "Idle" and st ~= "Resting") then
                    hitConfirmed = true
                    break
                end
                task.wait(0.05)
            end
            if hitConfirmed then break end
        end

        -- Pop cleanly up to +hoverH above the mob right after tagging it
        targetLookPos = nil
        local endP = getModelPosition(mobModel)
        if endP then
            glideSpeed = 160
            targetPos = Vector3.new(endP.X, endP.Y + hoverH, endP.Z)
            task.wait(0.1)
        end
        return hitConfirmed
    end

    spawnLoop("AutoConqFarm", function()
        if not S.haki.autoConqFarm then
            if wasActive then
                wasActive = false
                releaseConqHoldSafely()
                setConqStatus("Idle")
            end
            task.wait(0.35)
            return
        end
        wasActive = true

        local char = getChar()
        local hrp = getHRP(char)
        if not hrp or not isEntityAlive(char) then
            targetPos = nil
            targetLookPos = nil
            destroyHoverPad()
            setConqStatus("Waiting character...")
            task.wait(0.4)
            return
        end

        local minMobs = math.max(1, math.floor(tonumber(S.haki.conqMinMobs) or 4))
        local hoverH = math.clamp(tonumber(S.haki.conqHoverHeight) or 8.0, 5.0, 15.0)
        local chargeSec = math.clamp(tonumber(S.haki.conqChargeSec) or 1.5, 0.3, 4.0)

        local mobs = collectNearbyMobs(hrp.Position)
        if #mobs < minMobs then
            targetPos = nil
            targetLookPos = nil
            destroyHoverPad()
            setConqStatus(string.format("Need %d mobs (found %d)", minMobs, #mobs))
            task.wait(0.6)
            return
        end

        -- Check how many mobs are ALREADY stacked right below us
        local packed, centroid = getPackedAround(mobs, hrp.Position)

        -- Phase 1: Pull Idle/un-packed mobs via 1-hit from behind, then escort back above +hoverH
        if #packed < minMobs then
            local rallyCenter = centroid
            local candidatePool = mobs
            if #packed == 0 then
                local anchor, grp = pickBestCluster(mobs, minMobs)
                if not anchor then
                    targetPos = nil
                    targetLookPos = nil
                    destroyHoverPad()
                    setConqStatus(string.format("No cluster of %d mobs", minMobs))
                    task.wait(0.6)
                    return
                end
                rallyCenter = anchor.pos
                candidatePool = grp
            end

            local now = os.clock()
            local nextPull = nil
            local bestScore = math.huge
            for _, item in ipairs(candidatePool) do
                if item.model and item.model.Parent and isEntityAlive(item.model) then
                    local dToRally = horizDist(item.pos, rallyCenter)
                    if dToRally > (packedRadiusXZ * 0.72) and dToRally <= clusterMaxDist then
                        local recentPenalty = (pokedAt[item.model] and (now - pokedAt[item.model]) < 4.5) and 150 or 0
                        local idleBonus = (not item.aggro) and -30 or 0
                        local score = dToRally + recentPenalty + idleBonus
                        if score < bestScore then
                            bestScore = score
                            nextPull = item
                        end
                    end
                end
            end

            if nextPull then
                pokedAt[nextPull.model] = now
                setConqStatus(string.format("Aggro hit %d/%d (%dm)...", #packed, minMobs, math.floor(nextPull.hdist)))
                pullMobFromBehind(char, nextPull.model, hoverH)

                -- Escort pulled mob smoothly back to rallyCenter at +hoverH so it chases straight into the pack
                targetLookPos = nil
                local escTarget = Vector3.new(rallyCenter.X, rallyCenter.Y + hoverH, rallyCenter.Z)
                setConqStatus(string.format("Escorting %d/%d...", #packed, minMobs))
                glideTo(escTarget, 62, 2.8, function()
                    local mNow = collectNearbyMobs(hrp.Position)
                    local pNow = getPackedAround(mNow, hrp.Position)
                    return #pNow >= minMobs
                end)
            else
                targetLookPos = nil
                glideTo(Vector3.new(rallyCenter.X, rallyCenter.Y + hoverH, rallyCenter.Z), 130, 1.8)
            end

            -- Hold steadily at +hoverH above pack center while chasing mobs converge underneath
            targetLookPos = nil
            local convergeUntil = os.clock() + 1.4
            while os.clock() < convergeUntil and S.haki.autoConqFarm and S.live and not S.unloading do
                mobs = collectNearbyMobs(hrp.Position)
                packed, centroid = getPackedAround(mobs, hrp.Position)
                if #packed > 0 then
                    glideSpeed = 85
                    targetPos = Vector3.new(centroid.X, centroid.Y + hoverH, centroid.Z)
                end
                setConqStatus(string.format("Gathering %d/%d mobs...", #packed, minMobs))
                if #packed >= minMobs then break end
                task.wait(0.12)
            end
            if #packed < minMobs then
                return
            end
        end

        -- Phase 2: Stable Hover at +8 studs ABOVE the >= minMobs pack (for Conq only!)
        targetLookPos = nil
        glideSpeed = 80
        targetPos = Vector3.new(centroid.X, centroid.Y + hoverH, centroid.Z)

        local now = os.clock()
        local cdLeft = 20.4 - (now - (S.haki.lastConqAt or 0))
        if cdLeft > 0 then
            setConqStatus(string.format("Above +%.0f (%d mobs) | CD %.1fs", hoverH, #packed, cdLeft))
            task.wait(0.18)
            return
        end

        -- Ensure character is cleanly settled at +hoverH and in Idle before casting
        local settleUntil = os.clock() + 0.55
        while os.clock() < settleUntil and S.haki.autoConqFarm and S.live and not S.unloading do
            local st = tostring(char:GetAttribute("ServerState") or "Idle")
            if st == "Idle" and (hrp.Position - targetPos).Magnitude <= 3.0 then
                break
            end
            task.wait(0.05)
        end

        -- Re-verify >= minMobs are STILL stacked below before spending 20s cooldown
        mobs = collectNearbyMobs(hrp.Position)
        packed, centroid = getPackedAround(mobs, hrp.Position)
        if #packed < minMobs then
            return
        end
        targetPos = Vector3.new(centroid.X, centroid.Y + hoverH, centroid.Z)

        -- Phase 3: Cast Spirit Domination -> hold exactly chargeSec (1.5s) while tracking centroid -> Release
        isCharging = true
        S.haki.lastConqAt = os.clock()
        fireCharRemote("Conqueror", "Cast", false)
        local releaseAt = os.clock() + chargeSec
        while os.clock() < releaseAt and S.haki.autoConqFarm and S.live and not S.unloading do
            local mNow = collectNearbyMobs(hrp.Position)
            local pNow, cNow = getPackedAround(mNow, hrp.Position)
            if #pNow > 0 then
                packed, centroid = pNow, cNow
                glideSpeed = 70
                targetPos = Vector3.new(centroid.X, centroid.Y + hoverH, centroid.Z)
            end
            setConqStatus(string.format("Charging %.1fs (%d mobs)", math.max(0, releaseAt - os.clock()), #packed))
            task.wait(0.05)
        end
        isCharging = false
        fireCharRemote("Conqueror", "Release")
        S.haki.lastConqAt = os.clock()
        setConqStatus(string.format("Released! (%d mobs)", #packed))
        task.wait(0.35)
    end)

    S._conqFarm.stop = releaseConqHoldSafely
end

-- ============================================================================
-- AUTO MAIN QUEST / STORY ENGINE v2 (SEAMLESS, ALL-ARC, NON-STUCKABLE)
-- ============================================================================
local STORY_ARCS = {
    "Auto (Active / Next Story)",
    "Main Questline",
    "Heritage",
    "Shells Town",
    "Arlong Park",
    "Loguetown",
    "Alabasta",
    "The First Sea",
    "Skypiea",
    "Impel Down",
}

local function tpToCFrame(cf, forceInstant)
    moveToCFrame(cf, forceInstant)
end

;(function()
    local QuestlineData
    pcall(function()
        QuestlineData = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("Shared"):WaitForChild("QuestlineData"))
    end)

    local MenuQuests
    pcall(function()
        MenuQuests = require(LocalPlayer.PlayerGui:WaitForChild("MainGui"):WaitForChild("Menu"):WaitForChild("Quests"))
    end)

    local OptionOrder
    pcall(function()
        local oo = LocalPlayer.PlayerGui:FindFirstChild("MainGui")
            and LocalPlayer.PlayerGui.MainGui:FindFirstChild("ProximityInteract")
            and LocalPlayer.PlayerGui.MainGui.ProximityInteract:FindFirstChild("DialogueHandler")
            and LocalPlayer.PlayerGui.MainGui.ProximityInteract.DialogueHandler:FindFirstChild("OptionOrder")
        if oo then OptionOrder = require(oo) end
    end)

    local WantedPosters
    pcall(function()
        WantedPosters = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("Shared"):WaitForChild("WantedPosters"))
    end)

    local function getAllWantedPosters()
        local out = {}
        if type(WantedPosters) ~= "table" then return out end
        for _, fnName in ipairs({ "GetNotices", "GetIslandPosters", "GetBossPosters" }) do
            local fn = WantedPosters[fnName]
            if type(fn) == "function" then
                local ok, list = pcall(fn)
                if ok and type(list) == "table" then
                    for _, p in ipairs(list) do
                        if type(p) == "table" and type(p.Id) == "string" then
                            table.insert(out, p)
                        end
                    end
                end
            end
        end
        return out
    end

    local function findMatchingWantedPoster(hintText, regionName)
        if type(hintText) ~= "string" or hintText == "" then return nil end
        local low = hintText:lower()
        local regLow = type(regionName) == "string" and regionName:lower() or ""
        local sd = getServerData()
        local myFaction = sd.Faction or LocalPlayer:GetAttribute("Faction")
        local best, bestScore = nil, -1
        for _, p in ipairs(getAllWantedPosters()) do
            local dn = tostring(p.DisplayName or p.Name or ""):lower()
            local idLow = tostring(p.Id or ""):lower()
            local score = 0
            if dn ~= "" and low:find(dn, 1, true) then
                score = score + 100 + #dn
            elseif idLow ~= "" and low:find(idLow, 1, true) then
                score = score + 80 + #idLow
            end
            if score > 0 then
                if p.Faction and myFaction and p.Faction == myFaction then
                    score = score + 25
                elseif p.Faction and myFaction and p.Faction ~= myFaction then
                    score = score - 60
                end
                if regLow ~= "" and type(p.Region) == "string" and p.Region:lower() == regLow then
                    score = score + 15
                end
                if p.Kind == "Notice" then
                    score = score + 10
                end
                if score > bestScore then
                    bestScore = score
                    best = p
                end
            end
        end
        return best
    end

    local activeDialogueObj = nil
    local storyHoldingUnder = false
    local storyDrivingFish = false
    local lastStoryFishCaught = 0
    local lockedStoryMob = nil
    local lastCombatMobRef = nil
    local lastCombatMobHP = nil
    local stuckCooldowns = {}
    local syncedReachKeys = {}
    local seenActiveQuests = {}
    local lastProgressSig = ""
    local lastProgressAt = os.clock()
    local lastStage1At = 0
    local lastStage2At = 0
    local lastStoryInteractAt = 0
    local lastStoryMissionAt = 0
    local lastCutsceneSkipAt = 0
    local lastMinigameFireAt = 0

    local DECLINE_WORDS = {
        "not now", "nevermind", "never mind", "leave", "cancel", "back",
        "that's enough", "thats enough", "end dialogue", "no thanks",
        "later", "goodbye", "bye", "drop quest", "abandon", "decline", "refuse", "forget it",
    }

    local UTILITY_PROMPT_BLACKLIST = {
        "spawn boat", "recall", "barbershop", "bank", "set spawn",
        "fruit dealer", "shop", "store", "buy", "sell", "upgrade", "inventory",
    }

    local TAG_PRIORITY = {
        Claim = 10,
        Report = 12,
        Fight = 15,
        Quest = 20,
        MainQuest = 20,
        Choose = 21,
        Side = 23,
        SideQuest = 23,
        Line = 24,
        Repeatable = 26,
        Briefing = 40,
        Reminder = 40,
        Guidance = 42,
    }

    local function underSet(cf)
        if S._under and S._under.set then
            storyHoldingUnder = (cf ~= nil)
            S._under.set(cf)
        end
    end

    local function underRelease(returnCF)
        if storyHoldingUnder then
            storyHoldingUnder = false
            if S._under and S._under.release then
                S._under.release(returnCF)
            end
        end
    end

    local function isDeclineText(txt)
        if type(txt) ~= "string" then return false end
        local low = txt:lower()
        for _, w in ipairs(DECLINE_WORDS) do
            if low:find(w, 1, true) then return true end
        end
        return false
    end

    local function isQuestStepOption(opt)
        if type(opt) ~= "table" then return false end
        if opt.QuestStep == true then return true end
        if OptionOrder and type(OptionOrder.IsQuestStep) == "function" then
            local ok, res = pcall(OptionOrder.IsQuestStep, opt)
            if ok and res == true then return true end
        end
        local tag = opt.Tag or opt.Category or opt.Kind
        if type(tag) == "string" and TAG_PRIORITY[tag] and TAG_PRIORITY[tag] <= 30 then
            return true
        end
        return false
    end

    local function scoreDialogueOption(opt, idx, clickedSet)
        if type(opt) ~= "table" then return 99999 end
        local txt = tostring(opt.Text or opt.Label or opt.Title or opt.Name or "")
        local sig = tostring(idx) .. "::" .. txt
        local alreadyClicked = clickedSet and clickedSet[sig]
        local isQStep = isQuestStepOption(opt)
        local decline = isDeclineText(txt)

        -- 1. QuestStep options ALWAYS win (even if CloseDialogue == true — Claim/Accept/Report/Fight!)
        if isQStep and not decline then
            local tag = opt.Tag or opt.Category or opt.Kind
            local prio = (type(tag) == "string" and TAG_PRIORITY[tag]) or 18
            if OptionOrder and type(OptionOrder.GetPriority) == "function" then
                local ok, p = pcall(OptionOrder.GetPriority, opt)
                if ok and type(p) == "number" then prio = p end
            end
            return (alreadyClicked and 200 or 0) + prio + idx * 0.01
        end

        -- 2. Normal advance/continue option (non-close, non-decline)
        if not opt.CloseDialogue and not decline then
            return (alreadyClicked and 400 or 100) + idx
        end

        -- 3. CloseDialogue that is NOT explicitly a decline
        if opt.CloseDialogue and not decline then
            return (alreadyClicked and 700 or 500) + idx
        end

        -- 4. Explicit decline / leave / back -> last resort
        return (alreadyClicked and 950 or 850) + idx
    end

    local function closeActiveDialogue()
        local dlg = activeDialogueObj
        if not dlg or dlg.Destroyed then return end
        local opts = dlg.OptionDataByIndex
        if type(opts) == "table" and type(dlg.InvokeOption) == "function" then
            for _, opt in ipairs(opts) do
                if type(opt) == "table" and (opt.CloseDialogue or isDeclineText(opt.Text or opt.Label or "")) then
                    pcall(dlg.InvokeOption, dlg, opt, "stage")
                    return
                end
            end
        end
        if type(dlg.Close) == "function" then pcall(dlg.Close, dlg) end
        if type(dlg.Destroy) == "function" then pcall(dlg.Destroy, dlg) end
    end

    -- Smart Auto-Dialogue Advancer Hook v2 (NEVER skips QuestStep w/ CloseDialogue!)
    local function installDialogueAutoAdvancer()
        local dlgMod = LocalPlayer.PlayerGui:FindFirstChild("MainGui")
            and LocalPlayer.PlayerGui.MainGui:FindFirstChild("ProximityInteract")
            and LocalPlayer.PlayerGui.MainGui.ProximityInteract:FindFirstChild("DialogueHandler")
            and LocalPlayer.PlayerGui.MainGui.ProximityInteract.DialogueHandler:FindFirstChild("Dialogue")
        if not dlgMod then return end
        local ok, Dlg = pcall(require, dlgMod)
        if not ok or type(Dlg) ~= "table" or type(Dlg.DisplayCurrentDialogue) ~= "function" then return end
        if S.hookedDialogue then return end

        local origDisplay = Dlg.DisplayCurrentDialogue
        S.hookedDialogue = { mod = Dlg, orig = origDisplay }
        local clickedByDlg = setmetatable({}, { __mode = "k" })

        Dlg.DisplayCurrentDialogue = function(self, ...)
            activeDialogueObj = self
            local res = origDisplay(self, ...)
            if S.live and not S.unloading and (S.story.enabled or S.story.autoDialogue) then
                task.spawn(function()
                    task.wait(0.16)
                    if not S.live or S.unloading or self.Destroyed then return end
                    if not (S.story.enabled or S.story.autoDialogue) then return end
                    if type(self.SkipTyping) == "function" then
                        pcall(self.SkipTyping, self)
                    end
                    task.wait(0.10)
                    if self.Destroyed or not S.live or S.unloading then return end
                    local opts = self.OptionDataByIndex
                    if type(opts) == "table" and #opts > 0 and type(self.InvokeOption) == "function" then
                        local clicked = clickedByDlg[self]
                        if not clicked then
                            clicked = {}
                            clickedByDlg[self] = clicked
                        end
                        local bestOpt, bestIdx, bestScore = nil, nil, math.huge
                        for i, opt in ipairs(opts) do
                            local sc = scoreDialogueOption(opt, i, clicked)
                            if sc < bestScore then
                                bestScore = sc
                                bestOpt = opt
                                bestIdx = i
                            end
                        end
                        if bestOpt then
                            local txt = tostring(bestOpt.Text or bestOpt.Label or bestOpt.Title or bestOpt.Name or "")
                            clicked[tostring(bestIdx) .. "::" .. txt] = true
                            pcall(self.InvokeOption, self, bestOpt, "stage")
                        end
                    end
                end)
            end
            return res
        end
    end
    task.spawn(installDialogueAutoAdvancer)

    local activeMinigameUntil = 0
    local activeMinigameName = nil

    -- Universal 7-Minigame Auto-Completer v2 (server-safe timing + LockpickSetup + clean GUI/input unbind)
    local mgRemote = Remotes:FindFirstChild("MinigameEvent")
    if mgRemote and mgRemote:IsA("RemoteEvent") then
        addConn(mgRemote.OnClientEvent:Connect(function(mgName, action)
            if not S.live or S.unloading then return end
            if not (S.story.enabled and S.story.autoMinigames) then return end
            if type(mgName) ~= "string" or mgName == "" then return end
            if action == "Stop" or action == "End" or action == "Cancel" or action == "Close" then
                if activeMinigameName == mgName then
                    activeMinigameName = nil
                    activeMinigameUntil = 0
                end
                return
            end
            local now = os.clock()
            if now - lastMinigameFireAt < 0.35 then return end
            lastMinigameFireAt = now

            local waitSec = 1.15
            local lockSetup = nil
            if mgName == "Lockpick" then
                pcall(function()
                    local raw = LocalPlayer:GetAttribute("LockpickSetup")
                    if type(raw) == "string" then
                        lockSetup = HttpService:JSONDecode(raw)
                    end
                end)
                local ms = lockSetup and tonumber(lockSetup.MinSeconds) or 2.0
                waitSec = math.max(1.2, ms + 0.45)
            elseif mgName == "RiceballShaping" then
                waitSec = 11.5
            end

            activeMinigameName = mgName
            activeMinigameUntil = now + waitSec + 1.5
            lastProgressAt = now
            S.story.stuckSeconds = 0
            S.story.status = string.format("Minigame: %s (%.1fs)...", mgName, waitSec)

            task.spawn(function()
                if mgName == "Lockpick" and type(lockSetup) == "table" and type(lockSetup.Id) == "string" then
                    pcall(function() mgRemote:FireServer("Lockpick", "Shown", lockSetup.Id) end)
                end
                local tEnd = os.clock() + waitSec
                while os.clock() < tEnd and S.live and not S.unloading and activeMinigameName == mgName do
                    lastProgressAt = os.clock()
                    S.story.stuckSeconds = 0
                    task.wait(0.25)
                end
                if not S.live or S.unloading then return end
                if mgName == "Lockpick" and type(lockSetup) == "table" and type(lockSetup.Id) == "string" then
                    pcall(function() mgRemote:FireServer("Lockpick", "Progress", lockSetup.Id, tonumber(lockSetup.Pins) or 3, 3) end)
                    task.wait(0.12)
                end
                pcall(function()
                    mgRemote:FireServer(mgName, "End", "Complete")
                end)
                task.wait(0.35)
                -- Cleanly close client minigame GUI & unbind input sink!
                if type(firesignal) == "function" then
                    pcall(firesignal, mgRemote.OnClientEvent, mgName, "Stop")
                end
                pcall(function()
                    local cas = game:GetService("ContextActionService")
                    cas:UnbindAction("RiceballShapingInput")
                end)
                activeMinigameName = nil
                activeMinigameUntil = 0
                lastProgressAt = os.clock()
            end)
        end))
    end

    -- Cutscene Auto-Skipper
    local function isInCutscene(char)
        if char and (char:GetAttribute("InCutscene") == true or char:GetAttribute("Cutscene") == true) then
            return true
        end
        if LocalPlayer:GetAttribute("InCutscene") == true then return true end
        local pg = LocalPlayer:FindFirstChild("PlayerGui")
        if pg then
            for _, g in ipairs(pg:GetChildren()) do
                if g.Name == "RichDialougeGUI" and g:IsA("ScreenGui") and g.Enabled then
                    local skipBtn = g:FindFirstChild("DialogueSkipButton_skipScene", true)
                    if skipBtn and skipBtn:IsA("GuiButton") and skipBtn.Visible then
                        return true
                    end
                end
            end
        end
        return false
    end

    local function trySkipCutscene()
        if not (S.story.enabled and S.story.autoSkipCutscene) then return false end
        local now = os.clock()
        if now - lastCutsceneSkipAt < 0.5 then return false end
        local pg = LocalPlayer:FindFirstChild("PlayerGui")
        if not pg then return false end
        local skipped = false
        for _, g in ipairs(pg:GetChildren()) do
            if g:IsA("ScreenGui") and g.Enabled and (g.Name == "RichDialougeGUI" or g.Name:lower():find("cutscene") or g.Name:lower():find("dial")) then
                for _, d in ipairs(g:GetDescendants()) do
                    if d:IsA("GuiButton") and d.Visible then
                        local nl = d.Name:lower()
                        if nl:find("skipscene") or nl:find("skip_scene") or nl == "skip" or nl == "skipbutton" then
                            lastCutsceneSkipAt = now
                            if type(firesignal) == "function" then
                                pcall(firesignal, d.Activated)
                                pcall(firesignal, d.MouseButton1Click)
                            end
                            skipped = true
                        end
                    end
                end
            end
        end
        return skipped
    end

    -- Path & Instance Resolver (handles both live Instance & dot-separated path strings)
    local function resolveInstanceByPath(pathOrInst)
        if typeof(pathOrInst) == "Instance" then
            return pathOrInst.Parent and pathOrInst or nil
        end
        if type(pathOrInst) ~= "string" or pathOrInst == "" then return nil end
        local cur = game
        local first = true
        for seg in pathOrInst:gmatch("[^%.]+") do
            if first then
                first = false
                if seg == "Workspace" or seg == "workspace" then
                    cur = Workspace
                elseif seg == "ReplicatedStorage" then
                    cur = ReplicatedStorage
                elseif seg == "game" then
                    cur = game
                else
                    cur = cur:FindFirstChild(seg)
                end
            else
                if not cur then return nil end
                cur = cur:FindFirstChild(seg)
            end
            if not cur then return nil end
        end
        return cur
    end

    -- Enhanced NPC Finder (QuestNPCs, VisitingTrainers, Bosses, NPCs, all ProximityPrompts subfolders)
    local function findNPCModelByName(npcName, preferredIsland)
        if type(npcName) ~= "string" or npcName == "" then return nil end
        local targetLow = npcName:lower()
        local regions = Workspace:FindFirstChild("Map") and Workspace.Map:FindFirstChild("Regions")

        local function checkFolder(folder)
            if not folder then return nil end
            local exact = folder:FindFirstChild(npcName)
            if exact then return exact end
            for _, c in ipairs(folder:GetChildren()) do
                if c.Name:lower() == targetLow then return c end
                local ig = c:GetAttribute("IngameName") or c:GetAttribute("DisplayName") or c:GetAttribute("NPCName")
                if type(ig) == "string" and ig:lower() == targetLow then return c end
            end
            return nil
        end

        local function checkRegion(r)
            if not r then return nil end
            local pp = r:FindFirstChild("ProximityPrompts")
            if pp then
                for _, subName in ipairs({ "QuestNPCs", "VisitingTrainers", "NPCs", "Bosses", "Trainers" }) do
                    local found = checkFolder(pp:FindFirstChild(subName))
                    if found then return found end
                end
                for _, sub in ipairs(pp:GetChildren()) do
                    if sub:IsA("Folder") or sub:IsA("Model") then
                        local found = checkFolder(sub)
                        if found then return found end
                    end
                end
            end
            return nil
        end

        if regions then
            if preferredIsland then
                local found = checkRegion(regions:FindFirstChild(preferredIsland))
                if found then return found end
            end
            for _, r in ipairs(regions:GetChildren()) do
                local found = checkRegion(r)
                if found then return found end
            end
        end

        -- Also check Workspace.Entities / Workspace.NPCs
        local ent = Workspace:FindFirstChild("Entities")
        if ent then
            local found = checkFolder(ent)
            if found then return found end
        end
        return nil
    end

    local function getStoryArcOrder()
        local ordered = {}
        if type(QuestlineData) ~= "table" then return ordered end
        for name, data in pairs(QuestlineData) do
            if type(data) == "table" and type(data.Order) == "number" and type(data.QuestNames) == "table" then
                table.insert(ordered, { name = name, order = data.Order, data = data })
            end
        end
        table.sort(ordered, function(a, b) return a.order < b.order end)
        return ordered
    end

    local function isQuestCompleted(qName)
        local sd = getServerData()
        local comp = sd.Quests and sd.Quests.CompletedQuests and sd.Quests.CompletedQuests.NonRepeatable
        return type(comp) == "table" and comp[qName] == true
    end

    local function isQuestOnSkipCooldown(qName)
        local exp = stuckCooldowns[qName]
        return exp ~= nil and os.clock() < exp
    end

    local function getStoryGiverName(qName, arc)
        if not (arc and arc.data) then return nil end
        local sd = getServerData()
        local myFaction = sd.Faction or LocalPlayer:GetAttribute("Faction")
        if type(arc.data.FactionGivers) == "table" then
            local fg = arc.data.FactionGivers[qName]
            if type(fg) == "table" and myFaction and type(fg[myFaction]) == "string" then
                return fg[myFaction]
            end
        end
        if type(arc.data.QuestNpcNames) == "table" and type(arc.data.QuestNpcNames[qName]) == "string" then
            return arc.data.QuestNpcNames[qName]
        end
        return nil
    end

    -- Detect completed quests to update counter cleanly
    local function syncCompletedCounter(quests)
        for qName in pairs(seenActiveQuests) do
            if isQuestCompleted(qName) or (type(quests) == "table" and quests[qName] == nil) then
                seenActiveQuests[qName] = nil
                stuckCooldowns[qName] = nil
                if isQuestCompleted(qName) then
                    S.story.completedCount = (S.story.completedCount or 0) + 1
                end
            end
        end
    end

    local function resolveActiveOrNextStoryQuest(ignoreCooldowns)
        local sd = getServerData()
        local quests = sd.Quests or {}
        syncCompletedCounter(quests)
        local arcs = getStoryArcOrder()
        local selectedArc = S.story.arc or "Auto (Active / Next Story)"

        local candidateArcs = {}
        for _, entry in ipairs(arcs) do
            if selectedArc == "Auto (Active / Next Story)" or entry.name == selectedArc then
                table.insert(candidateArcs, entry)
            end
        end

        local function allowed(qName)
            return ignoreCooldowns or not isQuestOnSkipCooldown(qName)
        end

        -- 1. Any CLAIMABLE story quest in candidate arcs comes FIRST (instant turn-in!)
        for _, arc in ipairs(candidateArcs) do
            for _, qName in ipairs(arc.data.QuestNames or {}) do
                local qd = quests[qName]
                if type(qd) == "table" and allowed(qName) then
                    local sum = qd.TaskSummary or {}
                    if qd.Claimable == true or (tonumber(sum.Amount) and tonumber(sum.Amount) > 0 and (tonumber(sum.Progress) or 0) >= tonumber(sum.Amount)) then
                        return qName, qd, arc, true
                    end
                end
            end
        end

        -- 2. Any active Core story quest in candidate arcs
        for _, arc in ipairs(candidateArcs) do
            local list = (type(arc.data.Core) == "table" and #arc.data.Core > 0) and arc.data.Core or arc.data.QuestNames
            for _, qName in ipairs(list) do
                if type(quests[qName]) == "table" and allowed(qName) then
                    return qName, quests[qName], arc, true
                end
            end
            for _, qName in ipairs(arc.data.QuestNames or {}) do
                if type(quests[qName]) == "table" and allowed(qName) then
                    return qName, quests[qName], arc, true
                end
            end
        end

        -- 3. Next uncompleted story quest AFTER the highest completed quest in each arc
        -- (avoids looping back to bypassed/faction-specific quests like Strange Town, and prioritizes real story over tracked side quests!)
        for _, arc in ipairs(candidateArcs) do
            local list = (type(arc.data.Core) == "table" and #arc.data.Core > 0) and arc.data.Core or arc.data.QuestNames
            if type(list) == "table" and #list > 0 then
                local lastCompIdx = 0
                for idx, qName in ipairs(list) do
                    if isQuestCompleted(qName) then lastCompIdx = idx end
                end
                for idx = lastCompIdx + 1, #list do
                    local qName = list[idx]
                    if not isQuestCompleted(qName) and allowed(qName) then
                        return qName, nil, arc, false
                    end
                end
            end
        end

        -- 4. Earlier uncompleted story quests in candidate arcs (only if nothing after last completed quest remains)
        for _, arc in ipairs(candidateArcs) do
            local list = (type(arc.data.Core) == "table" and #arc.data.Core > 0) and arc.data.Core or arc.data.QuestNames
            for _, qName in ipairs(list or {}) do
                if not isQuestCompleted(qName) and allowed(qName) then
                    return qName, nil, arc, false
                end
            end
            for _, qName in ipairs(arc.data.QuestNames or {}) do
                if not isQuestCompleted(qName) and allowed(qName) then
                    return qName, nil, arc, false
                end
            end
        end

        -- 5. Fallback: tracked active non-PvP side quest in Auto mode (when no main story quest is available)
        if selectedArc == "Auto (Active / Next Story)" then
            for qName, qData in pairs(quests) do
                if type(qData) == "table" and qData.Tracked and qName ~= "CompletedQuests" and qName ~= "RepeatableCooldowns" and allowed(qName) then
                    local at = qData.ActiveTask and type(qData.Tasks) == "table" and qData.Tasks[qData.ActiveTask]
                    local tType = at and tostring(at.Type or "") or ""
                    if tType ~= "MissionQueued" then
                        return qName, qData, arcs[1], true
                    end
                end
            end
        end

        -- 5. If everything candidate was skipped on cooldown, release the earliest-expiring cooldown so we never deadlock!
        if not ignoreCooldowns and next(stuckCooldowns) ~= nil then
            local soonestQ, soonestExp = nil, math.huge
            for qn, exp in pairs(stuckCooldowns) do
                if exp < soonestExp then
                    soonestExp = exp
                    soonestQ = qn
                end
            end
            if soonestQ then
                stuckCooldowns[soonestQ] = nil
                return resolveActiveOrNextStoryQuest(true)
            end
        end

        return nil, nil, nil, false
    end

    local function resolveQuestMarkerAndTarget(qName, qData, arc)
        local targetInst = nil
        local markerTitle = nil

        -- 1. ActiveTask Markers (check TargetInstance, TargetPath, Position)
        if type(qData) == "table" and qData.ActiveTask and type(qData.Tasks) == "table" then
            local t = qData.Tasks[qData.ActiveTask]
            if type(t) == "table" and type(t.Markers) == "table" then
                for _, mk in ipairs(t.Markers) do
                    if type(mk) == "table" then
                        markerTitle = markerTitle or mk.Title
                        local inst = resolveInstanceByPath(mk.TargetInstance) or resolveInstanceByPath(mk.TargetPath)
                        if inst then
                            targetInst = inst
                            local p = getModelPosition(inst)
                            if p then return p, inst, mk.Title end
                        end
                        local vec = parseVector3(mk.Position)
                        if vec then return vec, targetInst, mk.Title end
                    end
                end
            end
        end

        -- 2. Native MenuQuests.GetObjectiveMarkerPosition
        if MenuQuests and type(MenuQuests.GetObjectiveMarkerPosition) == "function" then
            local ok, pos = pcall(MenuQuests.GetObjectiveMarkerPosition, qName)
            if ok and typeof(pos) == "Vector3" then return pos, targetInst, markerTitle end
        end

        -- 3. QuickAction.Track NPC
        if type(qData) == "table" and qData.ActiveTask and type(qData.Tasks) == "table" then
            local t = qData.Tasks[qData.ActiveTask]
            local qa = type(t) == "table" and t.QuickAction
            if type(qa) == "table" and type(qa.Track) == "string" then
                local npc = findNPCModelByName(qa.Track, arc and arc.data and arc.data.Island)
                if npc then
                    local p = getModelPosition(npc)
                    if p then return p, npc, qa.Track end
                end
            end
        end

        -- 4. Native MenuQuests.GetQuestGiverModel
        if MenuQuests and type(MenuQuests.GetQuestGiverModel) == "function" then
            local ok, mdl = pcall(MenuQuests.GetQuestGiverModel, qName)
            if ok and typeof(mdl) == "Instance" then
                local p = getModelPosition(mdl)
                if p then return p, mdl, mdl.Name end
            end
        end

        -- 5. FactionGivers / QuestNpcNames
        local giverName = getStoryGiverName(qName, arc)
        if giverName then
            local npc = findNPCModelByName(giverName, arc and arc.data and arc.data.Island)
            if npc then
                local p = getModelPosition(npc)
                if p then return p, npc, giverName end
            end
        end

        -- 6. Island region position fallback
        local island = arc and arc.data and arc.data.Island
        if island then
            local rPos = getRegionPosition(island)
            if rPos then return rPos, nil, island end
        end

        return nil, targetInst, markerTitle
    end

    local function resolveQuestNPCAndPrompt(qName, qData, arc, targetInst, markerPos)
        local myId = LocalPlayer.UserId
        if targetInst and targetInst.Parent then
            for _, scope in ipairs({ targetInst, targetInst.Parent, targetInst.Parent and targetInst.Parent.Parent }) do
                if scope and scope ~= Workspace and scope ~= Workspace:FindFirstChild("Map") then
                    local bestPP = nil
                    for _, d in ipairs(scope:GetDescendants()) do
                        if d:IsA("ProximityPrompt") and d.Enabled then
                            local owner = d:GetAttribute("QuestStepOwner")
                            if not (owner ~= nil and owner ~= 0 and owner ~= myId) then
                                if owner == myId then
                                    return d.Parent, d
                                end
                                bestPP = bestPP or d
                            end
                        end
                    end
                    if bestPP then
                        return bestPP.Parent, bestPP
                    end
                end
            end
        end

        local npc = nil
        if type(qData) == "table" and qData.ActiveTask and type(qData.Tasks) == "table" then
            local t = qData.Tasks[qData.ActiveTask]
            local qa = type(t) == "table" and t.QuickAction
            if type(qa) == "table" and type(qa.Track) == "string" then
                npc = findNPCModelByName(qa.Track, arc and arc.data and arc.data.Island)
            end
        end
        if not npc and MenuQuests and type(MenuQuests.GetQuestGiverModel) == "function" then
            local ok, mdl = pcall(MenuQuests.GetQuestGiverModel, qName)
            if ok and typeof(mdl) == "Instance" then npc = mdl end
        end
        if not npc then
            local giverName = getStoryGiverName(qName, arc)
            if giverName then
                npc = findNPCModelByName(giverName, arc and arc.data and arc.data.Island)
            end
        end

        -- CRITICAL: If this active task has an explicit markerPos (e.g. Stove / Ledger Box / Prop),
        -- NEVER return a quest-giver NPC that is > 25 studs away from markerPos (prevents Rika <-> Stove ping-pong!)
        if npc and markerPos then
            local nPos = getModelPosition(npc)
            if nPos and (nPos - markerPos).Magnitude > 25 then
                return nil, nil
            end
        end

        local pp = npc and npc:FindFirstChildWhichIsA("ProximityPrompt", true) or nil
        if pp and not pp.Enabled then pp = nil end
        return npc, pp
    end

    -- Safe Ground Raycast Helper (avoids falling into ocean/void after long cross-island glide)
    local function raycastSolidGround(x, yStart, z)
        local char = getChar()
        local params = RaycastParams.new()
        params.FilterType = Enum.RaycastFilterType.Exclude
        params.FilterDescendantsInstances = char and { char } or {}
        local res = Workspace:Raycast(Vector3.new(x, yStart, z), Vector3.new(0, -180, 0), params)
        if res and res.Instance and res.Instance:IsA("BasePart") and res.Instance.CanCollide and res.Instance.Name ~= "Water" then
            return res.Position
        end
        return nil
    end

    -- Safe Streaming Inter-Island Glide (never falls into ocean/void on unstreamed islands!)
    local function safeStoryMoveTo(destPos, keepGoing)
        local char = getChar()
        local hrp = getHRP(char)
        if not char or not hrp or not destPos then return false end

        local dist = (hrp.Position - destPos).Magnitude
        -- Short local move (<= 160 studs)
        if dist <= 160 then
            underRelease(nil)
            local targetPos = destPos + Vector3.new(0, 2.8, 0)
            local ground = raycastSolidGround(destPos.X, destPos.Y + 14, destPos.Z)
            if ground and math.abs(ground.Y - destPos.Y) <= 18 then
                targetPos = Vector3.new(destPos.X, ground.Y + 3.2, destPos.Z)
            end
            tpToCFrame(CFrame.new(targetPos), true)
            return true
        end

        -- Long / cross-island move (> 160 studs): sky-safe glide using S._under
        local cruiseY = math.max(hrp.Position.Y, destPos.Y) + 45
        local waypoints = {
            Vector3.new(hrp.Position.X, cruiseY, hrp.Position.Z),
            Vector3.new(destPos.X, cruiseY, destPos.Z),
            Vector3.new(destPos.X, destPos.Y + 8, destPos.Z),
        }
        -- For Skypiea or vertical jumps (> 800 studs Y delta), direct 3D glide is cleaner
        if math.abs(hrp.Position.Y - destPos.Y) > 600 then
            waypoints = {
                Vector3.new(destPos.X, destPos.Y + 10, destPos.Z),
            }
        end

        local speed = 390
        local curPos = hrp.Position
        for _, wp in ipairs(waypoints) do
            while keepGoing() do
                local c = getChar()
                local r = getHRP(c)
                if not c or not r then underRelease(nil) return false end
                local delta = wp - curPos
                local d = delta.Magnitude
                if d <= 14 then
                    curPos = wp
                    underSet(CFrame.new(curPos))
                    break
                end
                local dt = RunService.Heartbeat:Wait()
                local step = math.min(d, speed * math.clamp(dt, 0.008, 0.05))
                curPos = curPos + delta.Unit * step
                underSet(CFrame.new(curPos))
            end
            if not keepGoing() then
                underRelease(nil)
                return false
            end
        end

        -- Wait briefly for island floor to stream in before releasing hold!
        local streamDeadline = os.clock() + 1.4
        local landedPos = destPos + Vector3.new(0, 3.2, 0)
        while keepGoing() and os.clock() < streamDeadline do
            local ground = raycastSolidGround(destPos.X, destPos.Y + 25, destPos.Z)
            if ground then
                landedPos = Vector3.new(destPos.X, ground.Y + 3.2, destPos.Z)
                break
            end
            underSet(CFrame.new(destPos + Vector3.new(0, 6, 0)))
            task.wait(0.12)
        end

        underRelease(CFrame.new(landedPos))
        return true
    end

    -- Smart Prompt Scanner (respects QuestStepOwner, prefers targetInst, filters utility prompts)
    local function isPromptOwnedByOther(pp)
        local owner = pp and pp:GetAttribute("QuestStepOwner")
        return owner ~= nil and owner ~= 0 and owner ~= LocalPlayer.UserId
    end

    local function findBestNearbyPrompt(anchorPos, maxDist, hintText, targetInst)
        local myId = LocalPlayer.UserId
        if targetInst and targetInst.Parent then
            for _, scope in ipairs({ targetInst, targetInst.Parent, targetInst.Parent and targetInst.Parent.Parent }) do
                if scope and scope ~= Workspace and scope ~= Workspace:FindFirstChild("Map") then
                    local bestDirect = nil
                    for _, d in ipairs(scope:GetDescendants()) do
                        if d:IsA("ProximityPrompt") and d.Enabled and not isPromptOwnedByOther(d) then
                            if d:GetAttribute("QuestStepOwner") == myId then return d end
                            bestDirect = bestDirect or d
                        end
                    end
                    if bestDirect then return bestDirect end
                end
            end
        end

        if not anchorPos then return nil end
        local hintLow = type(hintText) == "string" and hintText:lower() or ""
        local hintWords = {}
        for w in hintLow:gmatch("[a-z]+") do
            if #w >= 4 then table.insert(hintWords, w) end
        end

        local containers = {}
        local qp = Workspace:FindFirstChild("QuestProps")
        if qp then table.insert(containers, qp) end
        local regions = Workspace:FindFirstChild("Map") and Workspace.Map:FindFirstChild("Regions")
        if regions then table.insert(containers, regions) end
        local ent = Workspace:FindFirstChild("Entities")
        if ent then table.insert(containers, ent) end

        local best, bestScore = nil, math.huge
        for _, folder in ipairs(containers) do
            for _, d in ipairs(folder:GetDescendants()) do
                if d:IsA("ProximityPrompt") and d.Enabled and d.Parent and not isPromptOwnedByOther(d) then
                    local pPos = getModelPosition(d.Parent)
                    if pPos then
                        local dist = (pPos - anchorPos).Magnitude
                        if dist <= maxDist then
                            local fullName = (tostring(d.ActionText or "") .. " " .. tostring(d.ObjectText or "") .. " " .. d.Parent.Name .. " " .. (d.Parent.Parent and d.Parent.Parent.Name or "")):lower()
                            local skipUtil = false
                            for _, uw in ipairs(UTILITY_PROMPT_BLACKLIST) do
                                if fullName:find(uw, 1, true) and not hintLow:find(uw, 1, true) then
                                    skipUtil = true
                                    break
                                end
                            end
                            if not skipUtil then
                                local bonus = 0
                                if d:GetAttribute("QuestStepOwner") == myId then
                                    bonus = bonus - 250
                                end
                                for _, hw in ipairs(hintWords) do
                                    if fullName:find(hw, 1, true) then
                                        bonus = bonus - 20
                                    end
                                end
                                -- Bonus for QuestProps folder
                                if qp and d:IsDescendantOf(qp) then
                                    bonus = bonus - 15
                                end
                                local sc = dist + bonus
                                if sc < bestScore then
                                    bestScore = sc
                                    best = d
                                end
                            end
                        end
                    end
                end
            end
        end
        return best
    end

    -- Smart Prompt Trigger (supports BOTH instant fireproximityprompt AND HoldDuration > 0 prompts!)
    local function triggerPromptSmart(pp, keepGoing)
        if not pp or not pp.Parent or not pp.Enabled then return false end
        local pPos = getModelPosition(pp.Parent)
        local hrp = getHRP()
        if pPos and hrp then
            local maxR = math.max(6, (pp.MaxActivationDistance or 10) - 2)
            if (hrp.Position - pPos).Magnitude > maxR then
                tpToCFrame(CFrame.new(pPos + Vector3.new(0, 2.2, 2.5)), true)
                task.wait(0.12)
            end
        end

        local ok = false
        if type(fireproximityprompt) == "function" then
            ok = pcall(fireproximityprompt, pp)
        end

        -- For HoldDuration > 0 prompts, also perform native InputHoldBegin/End
        if (pp.HoldDuration or 0) > 0.05 and pp.Parent and pp.Enabled then
            pcall(function() pp:InputHoldBegin() end)
            local holdEnd = os.clock() + math.min((pp.HoldDuration or 0.5) + 0.25, 3.8)
            while os.clock() < holdEnd and pp.Parent and pp.Enabled and (not keepGoing or keepGoing()) do
                task.wait(0.08)
            end
            pcall(function() pp:InputHoldEnd() end)
            ok = true
        end
        return ok
    end

    -- Story Mob Finder (private quest mob > exact WantedPoster MobType > name-matched mob > nearby hostile mob)
    local function findStoryMobTarget(markerPos, hintText, searchRadius, exactMobType)
        local ent = Workspace:FindFirstChild("Entities")
        local hrp = getHRP()
        if not ent or not hrp then return nil end
        local myId = LocalPlayer.UserId
        local radius = searchRadius or 180
        local hintLow = type(hintText) == "string" and hintText:lower() or ""
        local exactLow = type(exactMobType) == "string" and exactMobType ~= "" and exactMobType:lower() or nil

        local best, bestScore = nil, math.huge
        local myPrivMob = nil
        for _, m in ipairs(ent:GetChildren()) do
            if isMobEntity(m) and (isEntityAlive(m) or isEntityDowned(m)) then
                local priv = m:GetAttribute("QuestPrivateOwnerId")
                if not isForeignPrivateMob(m) then
                    local mPos = getModelPosition(m)
                    if mPos then
                        -- 1. Own private quest mob always wins!
                        if priv == myId then
                            myPrivMob = m
                            break
                        end
                        local rawMt = tostring(m:GetAttribute("MobType") or "")
                        local rawIg = tostring(m:GetAttribute("IngameName") or "")
                        local mLabel = (rawIg .. " " .. rawMt .. " " .. m.Name):lower()
                        local isCivilian = mLabel:find("civilian") or mLabel:find("citizen") or mLabel:find("villager") or mLabel:find("merchant")
                        local storyNeedsMarine = hintLow:find("marine") or hintLow:find("morgan") or hintLow:find("helmeppo") or hintLow:find("smoker") or hintLow:find("officer") or hintLow:find("captain") or hintLow:find("guard")
                        local skipFriendly = (not exactLow) and (not storyNeedsMarine) and S._faction.shouldSkipMob(m, false)
                        if not isCivilian and not skipFriendly then
                            local refPos = markerPos or hrp.Position
                            local dToRef = (mPos - refPos).Magnitude
                            local dToMe = (mPos - hrp.Position).Magnitude

                            -- 2. Exact WantedPoster / Notice MobType match (search whole island up to 1600 studs!)
                            if exactLow then
                                if rawMt:lower() == exactLow or m.Name:lower():find(exactLow, 1, true) then
                                    if dToRef <= 1600 and dToMe < bestScore then
                                        bestScore = dToMe
                                        best = m
                                    end
                                end
                            elseif markerPos and dToRef <= radius then
                                local nameBonus = 0
                                local mt = (rawMt ~= "" and rawMt or rawIg):lower()
                                if #mt >= 4 and hintLow:find(mt, 1, true) then
                                    nameBonus = -120
                                end
                                local sc = dToRef + nameBonus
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
        if myPrivMob then
            lockedStoryMob = myPrivMob
            return myPrivMob
        end
        -- Stick to lockedStoryMob until dead/gone so we never ping-pong between 2 nearby mobs!
        if lockedStoryMob and lockedStoryMob.Parent and isMobEntity(lockedStoryMob) and (isEntityAlive(lockedStoryMob) or isEntityDowned(lockedStoryMob)) then
            local lp = getModelPosition(lockedStoryMob)
            local lmt = tostring(lockedStoryMob:GetAttribute("MobType") or ""):lower()
            local matchExact = (not exactLow) or lmt == exactLow or lockedStoryMob.Name:lower():find(exactLow, 1, true)
            if lp and matchExact and (not markerPos or (lp - markerPos).Magnitude <= (exactLow and 1600 or (radius + 60))) then
                return lockedStoryMob
            end
        end
        lockedStoryMob = best
        return best
    end

    -- Under-Farm Story Combat (same rock-solid below-target pitch-up engine as AutoIslandBoss & ShipFarm!)
    local function fightStoryMobStep(mob, forceSkills, keepGoing)
        local char = getChar()
        local hrp = getHRP(char)
        local hum = getHum(char)
        if not char or not hrp or not hum or hum.Health <= 0 then return end
        local isDowned = mob and mob.Parent and mob:GetAttribute("ServerState") == "Unconscious"
        if not mob or not mob.Parent or (not isEntityAlive(mob) and not isDowned) then
            underRelease(nil)
            return
        end

        local mName = mob:GetAttribute("IngameName") or mob:GetAttribute("MobType") or mob.Name
        S.story.status = "Fighting: " .. tostring(mName)

        -- Reset anti-stuck timer whenever mob HP drops (so long boss fights NEVER falsely trigger anti-stuck!)
        local mHum = mob:FindFirstChildOfClass("Humanoid")
        local mHP = mHum and mHum.Health or nil
        if mob ~= lastCombatMobRef then
            lastCombatMobRef = mob
            lastCombatMobHP = mHP
            lastProgressAt = os.clock()
            S.story.stuckSeconds = 0
        elseif mHP and lastCombatMobHP and mHP < (lastCombatMobHP - 0.5) then
            lastCombatMobHP = mHP
            lastProgressAt = os.clock()
            S.story.stuckSeconds = 0
        end

        -- Always execute Unconscious story mobs immediately so kills count cleanly!
        if mob:GetAttribute("ServerState") == "Unconscious" then
            local mPos = getModelPosition(mob)
            if mPos then
                underRelease(nil)
                tpToCFrame(CFrame.new(mPos + Vector3.new(0, 2.2, 1.8)), true)
                fireCharRemote("Execute")
                task.wait(0.22)
                return
            end
        end

        -- Heal-In-Sky safety check
        local hpPct = (hum.MaxHealth > 0) and (hum.Health / hum.MaxHealth * 100) or 100
        if S.farm.healInSky and (hpPct <= (S.farm.healAtPct or 35) or S.farm.healingNow) then
            S.farm.healingNow = true
            S.story.status = string.format("Sky Heal (%.0f%%)...", hpPct)
            local mPos = getModelPosition(mob) or hrp.Position
            underSet(CFrame.new(mPos + Vector3.new(0, 115, 0)))
            if hpPct >= (S.farm.resumeAtPct or 75) then
                S.farm.healingNow = false
            end
            task.wait(0.25)
            return
        end

        if S.story.useUnderFarm then
            local mRoot = mob:FindFirstChild("HumanoidRootPart") or mob.PrimaryPart or mob:FindFirstChildWhichIsA("BasePart")
            if not mRoot then return end
            local depth = tonumber(S.story.underDepth) or 8.2
            local underPos = mRoot.Position - Vector3.new(0, depth, 0)
            local holdCF = CFrame.new(underPos) * CFrame.Angles(math.rad(90), 0, 0)
            underSet(holdCF)

            -- Auto-equip weapon if configured (checks WeaponInHand + cooldown)
            if S.story.autoEquipWeapon or S.farm.autoEquipWeapon then
                S._ensureWeaponEquipped(char)
            end

            -- Combat rotation (ensure M1 & Execute are active for story combat)
            local prevM1 = S.farm.autoM1
            local prevExec = S.farm.autoExecute
            local prevCrit = S.farm.autoCritical
            local prevSkills = S.farm.autoSkills
            S.farm.autoM1 = true
            S.farm.autoExecute = true
            if S.story.autoCritical then S.farm.autoCritical = true end
            if S.story.autoSkills or forceSkills then S.farm.autoSkills = true end
            executeCombatRotation(char, forceSkills or S.story.autoSkills)
            S.farm.autoM1 = prevM1
            S.farm.autoExecute = prevExec
            S.farm.autoCritical = prevCrit
            S.farm.autoSkills = prevSkills
            task.wait(0.08)
        else
            underRelease(nil)
            local activeMob = mob
            followTargetGetter(function()
                if not keepGoing() or not activeMob or not activeMob.Parent then return nil end
                return computeFarmTargetCF(activeMob)
            end)
            local tPos = getModelPosition(mob)
            if tPos and (hrp.Position - tPos).Magnitude <= ((S.farm.distance or 4.5) + 8) then
                executeCombatRotation(char, forceSkills or S.story.autoSkills)
            end
            task.wait(0.10)
        end
    end

    -- 4-Stage Anti-Stuck Watchdog
    local function handleAntiStuck(qName, qData, arc, activeTask, prog, sumProg, markerPos, hintText, targetInst, keepGoing)
        local sig = tostring(qName) .. "|" .. tostring(activeTask) .. "|" .. tostring(prog) .. "|" .. tostring(sumProg)
        local now = os.clock()
        if sig ~= lastProgressSig then
            lastProgressSig = sig
            lastProgressAt = now
            lastStage1At = 0
            lastStage2At = 0
            S.story.stuckSeconds = 0
            return false
        end

        local elapsed = now - lastProgressAt
        S.story.stuckSeconds = math.floor(elapsed)
        local qe = Remotes:FindFirstChild("QuestEvent")
        local qft = Remotes:FindFirstChild("QuestFastTravel")

        -- Stage 1 (8s): Re-sync reach locations, re-track, widen nearby prompt scan
        if elapsed >= 8 and (now - lastStage1At >= 5) then
            lastStage1At = now
            S.story.status = "Anti-Stuck S1: Resync & wide scan..."
            if qe then
                pcall(function() qe:FireServer("RequestReachLocationSync") end)
                pcall(function() qe:FireServer("Track", qName, true) end)
            end
            local hrp = getHRP()
            local widePP = findBestNearbyPrompt(markerPos or (hrp and hrp.Position), 80, hintText, targetInst)
            if widePP then
                triggerPromptSmart(widePP, keepGoing)
            end
        end

        -- Stage 2 (16s): Close hung dialogue, fire native QuestFastTravel, QuickAction rows, ReachedLocation/Claim
        if elapsed >= 16 and (now - lastStage2At >= 6) then
            lastStage2At = now
            S.story.status = "Anti-Stuck S2: FastTravel & Unstick..."
            closeActiveDialogue()
            if qft and qft:IsA("RemoteEvent") and activeTask then
                pcall(function() qft:FireServer("RequestObjectiveTravel", qName, activeTask) end)
            end
            if qe and activeTask then
                pcall(function() qe:FireServer("ReachedLocation", qName, activeTask) end)
                pcall(function() qe:FireServer("Claim", qName) end)
            end
            if MenuQuests and type(MenuQuests.GetQuickActionMenuRows) == "function" then
                local okRows, rows = pcall(MenuQuests.GetQuickActionMenuRows, qName)
                if okRows and type(rows) == "table" then
                    for _, row in ipairs(rows) do
                        if type(row) == "table" then
                            local cb = row.OnClick or row.Callback or row.Action
                            if type(cb) == "function" then
                                pcall(cb)
                                break
                            end
                        end
                    end
                end
            end
            -- Slight position nudge around marker in case prompt requires repositioning
            if markerPos then
                local angle = (now * 1.7) % (math.pi * 2)
                local offset = Vector3.new(math.cos(angle) * 5, 2.5, math.sin(angle) * 5)
                safeStoryMoveTo(markerPos + offset, keepGoing)
            end
        end

        -- Stage 3 (28s): Put stuck quest on temporary 75s cooldown & rotate cleanly!
        if elapsed >= 28 and S.story.antiStuckSkip then
            stuckCooldowns[qName] = now + 75
            S.story.skipCount = (S.story.skipCount or 0) + 1
            S.story.status = "Skipped stuck: " .. tostring(qName) .. " (75s CD)"
            underRelease(nil)
            closeActiveDialogue()
            lastProgressSig = ""
            lastProgressAt = now
            S.story.stuckSeconds = 0
            return true
        end

        return false
    end

    local function runStoryStepOnce()
        local keepGoing = function() return S.live and not S.unloading and S.story.enabled end
        local char = getChar()
        local hrp = getHRP(char)
        local hum = getHum(char)
        if not char or not hrp or not hum or hum.Health <= 0 then
            underRelease(nil)
            S.story.status = "Waiting for character..."
            task.wait(0.5)
            return
        end

        -- Pause story loop cleanly while auto-completing an active minigame
        if activeMinigameName and os.clock() < activeMinigameUntil then
            underRelease(nil)
            lastProgressAt = os.clock()
            S.story.stuckSeconds = 0
            task.wait(0.3)
            return
        end

        -- Handle active cutscenes cleanly without fighting character CFrame
        if isInCutscene(char) then
            underRelease(nil)
            S.story.status = "In Cutscene (Auto-Skipping)..."
            trySkipCutscene()
            task.wait(0.35)
            return
        end
        trySkipCutscene()

        local qName, qData, arc, isActive = resolveActiveOrNextStoryQuest(false)
        if not qName then
            underRelease(nil)
            S.story.currentQuest = "All Done"
            S.story.currentTask = "-"
            S.story.status = "All quests done in selected arc!"
            task.wait(1.0)
            return
        end

        S.story.currentQuest = qName
        local qe = Remotes:FindFirstChild("QuestEvent")
        local proxAction = Remotes:FindFirstChild("ProximityAction")

        -- Request initial ReachLocation sync once per quest
        if not syncedReachKeys[qName] and qe then
            syncedReachKeys[qName] = true
            pcall(function() qe:FireServer("RequestReachLocationSync") end)
        end

        -- ====================================================================
        -- CASE A: Quest not started yet -> start directly or glide to giver
        -- ====================================================================
        if not isActive then
            underRelease(nil)
            S.story.currentTask = "Starting quest"
            S.story.status = "Starting: " .. qName

            if handleAntiStuck(qName, nil, arc, "Start", 0, 0, nil, qName, nil, keepGoing) then
                return
            end

            if MenuQuests and type(MenuQuests.QuestStart) == "function" then
                pcall(MenuQuests.QuestStart, qName)
            end
            if qe then
                pcall(function() qe:FireServer("Start", qName) end)
            end
            task.wait(0.5)

            local sdAfter = getServerData()
            if not (sdAfter.Quests and sdAfter.Quests[qName]) then
                local npc, pp = resolveQuestNPCAndPrompt(qName, nil, arc, nil)
                local giverPos = (npc and getModelPosition(npc))
                    or (arc and arc.data and arc.data.Island and getRegionPosition(arc.data.Island))
                if giverPos then
                    S.story.status = "Gliding -> Giver (" .. tostring(npc and npc.Name or qName) .. ")"
                    if safeStoryMoveTo(giverPos + Vector3.new(0, 0, 3), keepGoing) then
                        task.wait(0.2)
                        npc, pp = resolveQuestNPCAndPrompt(qName, nil, arc, nil)
                        if not pp then
                            pp = findBestNearbyPrompt(giverPos, 28, (npc and npc.Name or "") .. " " .. qName, npc)
                        end
                        if pp then
                            triggerPromptSmart(pp, keepGoing)
                        end
                    end
                end
            end
            task.wait(0.45)
            return
        end

        seenActiveQuests[qName] = true

        -- Ensure quest is tracked so server markers & reach targets stay synced
        if qData.Tracked == false and qe then
            pcall(function() qe:FireServer("Track", qName, true) end)
        end

        -- ====================================================================
        -- CASE B: Quest is Claimable -> claim directly or glide to claim NPC
        -- ====================================================================
        local sum = qData.TaskSummary or {}
        local isReady = qData.Claimable == true
            or (tonumber(sum.Amount) and tonumber(sum.Amount) > 0 and (tonumber(sum.Progress) or 0) >= tonumber(sum.Amount))

        if isReady then
            underRelease(nil)
            S.story.currentTask = "Ready to Claim"
            S.story.status = "Claiming: " .. qName

            if MenuQuests and type(MenuQuests.ClaimQuestFromNPC) == "function" then
                pcall(MenuQuests.ClaimQuestFromNPC, qName)
            end
            if qe then
                pcall(function() qe:FireServer("Claim", qName) end)
            end
            task.wait(0.4)

            -- Check if already claimed
            local sdCheck = getServerData()
            if not (sdCheck.Quests and sdCheck.Quests[qName]) then
                syncCompletedCounter(sdCheck.Quests or {})
                return
            end

            local mPos, tInst = resolveQuestMarkerAndTarget(qName, qData, arc)
            local npc, pp = resolveQuestNPCAndPrompt(qName, qData, arc, tInst)
            local claimPos = (npc and getModelPosition(npc)) or mPos

            if handleAntiStuck(qName, qData, arc, "Claim", 1, sum.Progress or 0, claimPos, qName, npc or tInst, keepGoing) then
                return
            end

            if claimPos and (hrp.Position - claimPos).Magnitude > 12 then
                S.story.status = "Gliding -> Claim NPC (" .. tostring(npc and npc.Name or qName) .. ")"
                safeStoryMoveTo(claimPos + Vector3.new(0, 0, 3), keepGoing)
                task.wait(0.2)
                npc, pp = resolveQuestNPCAndPrompt(qName, qData, arc, tInst)
            end
            if not pp and claimPos then
                pp = findBestNearbyPrompt(claimPos, 24, (npc and npc.Name or "") .. " " .. qName, npc or tInst)
            end
            if pp then
                if proxAction then
                    pcall(function()
                        proxAction:FireServer("QuestlineReport", pp, {
                            QuestName = qName,
                            TaskName = qData.ActiveTask,
                            ExpectedProgress = sum.Progress or 0,
                        })
                    end)
                end
                triggerPromptSmart(pp, keepGoing)
            end
            task.wait(0.45)
            return
        end

        -- ====================================================================
        -- CASE C: Active Task Execution
        -- ====================================================================
        local activeTask = qData.ActiveTask
        local tData = (activeTask and type(qData.Tasks) == "table") and qData.Tasks[activeTask] or nil
        if not tData and type(qData.Tasks) == "table" then
            for tn, td in pairs(qData.Tasks) do
                if type(td) == "table" and not td.Complete then
                    activeTask, tData = tn, td
                    break
                end
            end
        end

        if not tData then
            S.story.currentTask = "Waiting..."
            S.story.status = "Syncing task state..."
            if handleAntiStuck(qName, qData, arc, "Sync", 0, sum.Progress or 0, nil, qName, nil, keepGoing) then
                return
            end
            task.wait(0.45)
            return
        end

        local tType = tostring(tData.Type or "")
        local lowerType = tType:lower()
        local qa = type(tData.QuickAction) == "table" and tData.QuickAction or {}
        local verb = tostring(qa.Verb or "")
        local prog = tonumber(tData.Progress) or 0
        local amt = tonumber(tData.Amount) or 1
        local desc = tostring(tData.DisplayDescription or tData.Description or "")
        S.story.currentTask = string.format("%s (%d/%d) [%s]", tostring(activeTask), prog, amt, tType)

        local markerPos, targetInst, markerTitle = resolveQuestMarkerAndTarget(qName, qData, arc)
        local hintText = table.concat({
            tostring(qName), tostring(activeTask), tostring(markerTitle or ""),
            tostring(qa.Track or ""), verb, desc,
        }, " ")

        -- Run 4-stage anti-stuck monitor (skip anti-stuck nudges while actively fishing!)
        local isFishTaskEarly = tType == "CaughtPull" or verb == "Fish" or lowerType:find("caught") or lowerType:find("fish")
        local fishActivelyWorking = isFishTaskEarly and storyDrivingFish
            and not tostring(S.fish.status or ""):find("Equip Fishing Rod", 1, true)
            and not tostring(S.fish.status or ""):find("sold out", 1, true)
        if not fishActivelyWorking then
            if handleAntiStuck(qName, qData, arc, activeTask, prog, sum.Progress or 0, markerPos, hintText, targetInst, keepGoing) then
                return
            end
        else
            lastProgressAt = os.clock()
            S.story.stuckSeconds = 0
        end

        -- --------------------------------------------------------------------
        -- 1. ReachLocation / Voyage / Island Arrival Tasks
        -- --------------------------------------------------------------------
        local reachKey = tostring(qName) .. "::" .. tostring(activeTask)
        local rt = S.quest.reachTargets[reachKey]
        local isReachType = rt ~= nil
            or lowerType:find("reach") or lowerType:find("location")
            or lowerType:find("arrive") or lowerType:find("voyage") or lowerType:find("visit")

        if isReachType then
            local rPos = (rt and typeof(rt.Position) == "Vector3" and rt.Position) or markerPos
            if rPos then
                S.story.status = "Gliding -> Reach (" .. tostring(activeTask) .. ")"
                if safeStoryMoveTo(rPos, keepGoing) then
                    if qe then
                        pcall(function() qe:FireServer("ReachedLocation", qName, activeTask) end)
                    end
                    -- Tiny movement step inside trigger zone in case server uses Touch/Magnitude polling
                    local h2 = getHum()
                    if h2 then pcall(function() h2:MoveTo(rPos + Vector3.new(2, 0, 0)) end) end
                    task.wait(0.35)
                end
                return
            end
        end

        -- --------------------------------------------------------------------
        -- 1B. Wanted / Notice Board Poster Tasks (e.g. "Take the notice" -> StartWanted)
        -- --------------------------------------------------------------------
        local rawDesc = tostring(tData.Description or "")
        local rawDescLow = rawDesc:lower()
        local titleLow = tostring(markerTitle or ""):lower()
        local matchedPoster = findMatchingWantedPoster(rawDesc .. " " .. tostring(activeTask) .. " " .. desc, arc and arc.data and arc.data.Island)
        local isTakeNoticeTask = matchedPoster ~= nil and (
            verb == "Take"
            or tostring(activeTask):lower():find("take")
            or rawDescLow:find("take ")
            or rawDescLow:find("off the poster")
            or rawDescLow:find("poster wall")
            or titleLow:find("poster")
            or titleLow:find("board")
        )

        if isTakeNoticeTask then
            underRelease(nil)
            if markerPos and (hrp.Position - markerPos).Magnitude > 18 then
                S.story.status = "Gliding -> Poster Board (" .. tostring(matchedPoster.DisplayName or matchedPoster.Id) .. ")"
                if not safeStoryMoveTo(markerPos, keepGoing) then return end
                task.wait(0.2)
            end
            local be = Remotes:FindFirstChild("BountyEvent")
            if be and be:IsA("RemoteEvent") then
                S.story.status = "Taking Notice: " .. tostring(matchedPoster.DisplayName or matchedPoster.Id)
                pcall(function()
                    be:FireServer("StartWanted", matchedPoster.Id)
                end)
                task.wait(0.6)
                return
            end
        end

        -- --------------------------------------------------------------------
        -- 2. Carry / Heavy Object / QuestSense / Equip Tasks
        -- --------------------------------------------------------------------
        local carrying = char:GetAttribute("CarryingObject") == true or char:GetAttribute("Carrying") == true
        if carrying and markerPos then
            S.story.status = "Delivering object -> " .. tostring(activeTask)
            if safeStoryMoveTo(markerPos, keepGoing) then
                local throwRem = Remotes:FindFirstChild("ThrowHeavyObject")
                if throwRem and throwRem:IsA("RemoteEvent") then
                    pcall(function() throwRem:FireServer() end)
                end
                local pp = findBestNearbyPrompt(markerPos, 24, hintText, targetInst)
                if pp then triggerPromptSmart(pp, keepGoing) end
            end
            task.wait(0.35)
            return
        end

        if lowerType:find("sense") or desc:lower():find("quest sense") then
            local qse = Remotes:FindFirstChild("QuestSenseEvent")
            if qse and qse:IsA("RemoteEvent") then
                S.story.status = "Triggering Quest Sense..."
                pcall(function() qse:FireServer("Toggle") end)
                task.wait(0.5)
            end
        end

        if lowerType:find("equip") and char:GetAttribute("WeaponInHand") ~= true then
            S.story.status = "Equipping weapon..."
            S._ensureWeaponEquipped(char)
            task.wait(0.35)
        end

        -- --------------------------------------------------------------------
        -- 2B. Escort Tasks (e.g. Verb == "Escort" — clear Patrols + guide NPC to EscortGoal!)
        -- --------------------------------------------------------------------
        if verb == "Escort" or rawDescLow:find("escort") or rawDescLow:find("walk .* home") then
            -- 1. Clear any hostile patrol/enemy markers in Workspace.Entities first!
            local escortGoalPos = nil
            local patrolMob = nil
            if type(tData.Markers) == "table" then
                for _, mk in ipairs(tData.Markers) do
                    if type(mk) == "table" then
                        local inst = resolveInstanceByPath(mk.TargetInstance) or resolveInstanceByPath(mk.TargetPath)
                        local tp = tostring(mk.TargetPath or "")
                        local mt = tostring(mk.Title or ""):lower()
                        if tp:find("EscortGoal", 1, true) or mt:find("diner") or mt:find("goal") or mt:find("home") or mt:find("safe") then
                            escortGoalPos = (inst and getModelPosition(inst)) or parseVector3(mk.Position)
                        elseif inst then
                            local mobMdl = inst:IsA("Model") and inst or inst:FindFirstAncestorOfClass("Model")
                            if mobMdl and isMobEntity(mobMdl) and isEntityAlive(mobMdl) then
                                patrolMob = mobMdl
                            end
                        end
                    end
                end
            end

            if patrolMob and S.story.autoCombat then
                fightStoryMobStep(patrolMob, false, keepGoing)
                return
            end

            -- 2. Walk smoothly toward EscortGoal so escorted NPC follows us cleanly!
            local goal = escortGoalPos or markerPos
            if goal then
                underRelease(nil)
                local distGoal = (hrp.Position - goal).Magnitude
                if distGoal > 8 then
                    S.story.status = string.format("Escorting -> %s (%.0fm)", tostring(markerTitle or "Goal"), distGoal)
                    -- Step along the ground smoothly (max 14 studs per step) so follower NPC never loses tether
                    local dir = goal - hrp.Position
                    local stepPos = (distGoal <= 14) and goal or (hrp.Position + dir.Unit * 12)
                    local ground = raycastSolidGround(stepPos.X, stepPos.Y + 20, stepPos.Z)
                    if ground then stepPos = Vector3.new(stepPos.X, ground.Y + 3.2, stepPos.Z) end
                    tpToCFrame(CFrame.new(stepPos), true)
                    local h2 = getHum()
                    if h2 then pcall(function() h2:MoveTo(goal) end) end
                    task.wait(0.45)
                else
                    if qe then pcall(function() qe:FireServer("ReachedLocation", qName, activeTask) end) end
                    task.wait(0.4)
                end
                return
            end
        end

        -- --------------------------------------------------------------------
        -- 2C. Fishing Tasks (e.g. Type == "CaughtPull", Verb == "Fish" -> reuse AutoFish!)
        -- --------------------------------------------------------------------
        local isFishTask = tType == "CaughtPull" or verb == "Fish" or lowerType:find("caught") or lowerType:find("fish")
        if isFishTask then
            underRelease(nil)
            if markerPos and (hrp.Position - markerPos).Magnitude > 10 then
                if storyDrivingFish then
                    storyDrivingFish = false
                    S.fish.enabled = false
                end
                S.story.status = "Gliding -> Fishing Spot (" .. tostring(markerTitle or activeTask) .. ")"
                if not safeStoryMoveTo(markerPos, keepGoing) then return end
                task.wait(0.25)
            end
            if not storyDrivingFish then
                storyDrivingFish = true
                lastStoryFishCaught = S.fish.caught or 0
                S.fish.autoEquipRod = true
                S.fish.autoFaceWater = true
                S.fish.autoBuyBait = true
                S.fish.enabled = true
            end
            if (S.fish.caught or 0) ~= lastStoryFishCaught then
                lastStoryFishCaught = S.fish.caught or 0
                lastProgressAt = os.clock()
                S.story.stuckSeconds = 0
            end
            S.story.status = "Fishing: " .. tostring(S.fish.status)
            task.wait(0.4)
            return
        elseif storyDrivingFish then
            storyDrivingFish = false
            S.fish.enabled = false
        end

        -- --------------------------------------------------------------------
        -- 3. Party / Mission Tasks
        -- --------------------------------------------------------------------
        if S.story.autoMission and (tType == "PartyCreated" or tType == "MissionDispatched" or tType == "MissionFinished" or verb == "Dispatch" or verb == "Form") then
            local now = os.clock()
            if now - lastStoryMissionAt >= 3.0 then
                lastStoryMissionAt = now
                local pr = Remotes:FindFirstChild("PartyRequest")
                local mr = Remotes:FindFirstChild("MissionRequest")
                if tType == "PartyCreated" or verb == "Form" then
                    S.story.status = "Creating solo party..."
                    if pr and pr:IsA("RemoteFunction") then
                        pcall(function() pr:InvokeServer("Create") end)
                    end
                else
                    S.story.status = "Dispatching mission..."
                    if mr and mr:IsA("RemoteFunction") then
                        pcall(function() mr:InvokeServer("Dispatch") end)
                    end
                end
            end
            local mob = findStoryMobTarget(markerPos, hintText, 240)
            if mob and S.story.autoCombat then
                fightStoryMobStep(mob, false, keepGoing)
                return
            end
            task.wait(0.4)
            return
        end

        -- --------------------------------------------------------------------
        -- 4. Combat / Boss / Duel / StyleMove / Technique / Wanted Notice Kill Tasks
        -- --------------------------------------------------------------------
        local descLow = desc:lower()
        local posterMobType = (matchedPoster and not isTakeNoticeTask and type(matchedPoster.MobType) == "string") and matchedPoster.MobType or nil
        local isCombatTask = verb == "Fight"
            or posterMobType ~= nil
            or lowerType:find("kill") or lowerType:find("defeat") or lowerType:find("beat")
            or lowerType:find("wanted") or lowerType:find("bounty") or lowerType:find("notice")
            or lowerType:find("style") or lowerType:find("technique") or lowerType:find("boss")
            or lowerType:find("combat") or lowerType:find("duel")
            or rawDescLow:find("defeat ") or rawDescLow:find("beat ") or rawDescLow:find("kill ")

        -- StyleMoveTaught ("Learn the technique" after duel) is a talk-to-trainer task unless a private duel mob is alive
        if lowerType == "stylemovetaught" then
            isCombatTask = false
        end

        local mobTarget = findStoryMobTarget(markerPos, hintText, isCombatTask and 240 or 90, posterMobType)
        -- Only fight ambient non-private mobs if it's actually a combat task!
        local mobPriv = mobTarget and mobTarget:GetAttribute("QuestPrivateOwnerId")
        if mobTarget and not isCombatTask and (not mobPriv or mobPriv == 0 or isForeignPrivateMob(mobTarget)) then
            mobTarget = nil
        end

        if (isCombatTask or mobTarget) and S.story.autoCombat then
            if mobTarget then
                local forceSkills = lowerType:find("technique") ~= nil or lowerType:find("style") ~= nil
                fightStoryMobStep(mobTarget, forceSkills, keepGoing)
                return
            end

            -- Combat task, but mob/duel hasn't spawned yet -> glide to marker & trigger NPC / Sigil
            underRelease(nil)
            if markerPos then
                if (hrp.Position - markerPos).Magnitude > 16 then
                    S.story.status = "Gliding -> Combat Area (" .. tostring(activeTask) .. ")"
                    safeStoryMoveTo(markerPos, keepGoing)
                    task.wait(0.25)
                else
                    S.story.status = "Waiting/Triggering target (" .. tostring(posterMobType or activeTask) .. ")..."
                    if not posterMobType and os.clock() - lastStoryInteractAt >= 2.0 then
                        lastStoryInteractAt = os.clock()
                        local npc, pp = resolveQuestNPCAndPrompt(qName, qData, arc, targetInst)
                        if not pp then
                            pp = findBestNearbyPrompt(markerPos, 28, hintText, targetInst)
                        end
                        if pp then
                            if proxAction then
                                pcall(function()
                                    proxAction:FireServer("QuestlineReport", pp, {
                                        QuestName = qName,
                                        TaskName = activeTask,
                                        ExpectedProgress = prog,
                                    })
                                end)
                            end
                            triggerPromptSmart(pp, keepGoing)
                        end
                    end
                    task.wait(0.35)
                end
                return
            end
        end

        -- --------------------------------------------------------------------
        -- 5. Universal Interact / Take / Poster / Prop / NPC Talk / Report
        -- --------------------------------------------------------------------
        underRelease(nil)
        local npc, pp = resolveQuestNPCAndPrompt(qName, qData, arc, targetInst, markerPos)
        local destPos = (pp and getModelPosition(pp.Parent)) or markerPos or (npc and getModelPosition(npc))

        if destPos then
            if (hrp.Position - destPos).Magnitude > 9 then
                S.story.status = "Gliding -> " .. tostring(markerTitle or (npc and npc.Name) or activeTask)
                if not safeStoryMoveTo(destPos, keepGoing) then return end
                task.wait(0.2)
                -- Re-resolve targetInst/NPC/prompt now that the area has streamed in!
                markerPos, targetInst, markerTitle = resolveQuestMarkerAndTarget(qName, qData, arc)
                npc, pp = resolveQuestNPCAndPrompt(qName, qData, arc, targetInst, markerPos)
                destPos = (pp and getModelPosition(pp.Parent)) or markerPos or (npc and getModelPosition(npc)) or destPos
            end

            if os.clock() - lastStoryInteractAt >= 1.15 then
                lastStoryInteractAt = os.clock()
                S.story.status = "Interacting: " .. tostring(markerTitle or (npc and npc.Name) or activeTask)

                if not pp then
                    pp = findBestNearbyPrompt(destPos, 18, hintText, targetInst or npc)
                end

                if pp then
                    if proxAction then
                        pcall(function()
                            proxAction:FireServer("QuestlineReport", pp, {
                                QuestName = qName,
                                TaskName = activeTask,
                                ExpectedProgress = prog,
                            })
                        end)
                    end
                    triggerPromptSmart(pp, keepGoing)
                else
                    -- Fallback: fire ReachedLocation in case this QuestStep is location-triggered
                    if qe then
                        pcall(function() qe:FireServer("ReachedLocation", qName, activeTask) end)
                    end
                end
            end
        else
            S.story.status = "No marker yet for: " .. tostring(activeTask)
        end

        task.wait(0.32)
    end

    S._story = {
        reset = function(clearSkips)
            underRelease(nil)
            closeActiveDialogue()
            if storyDrivingFish then
                storyDrivingFish = false
                S.fish.enabled = false
            end
            activeMinigameName = nil
            activeMinigameUntil = 0
            lockedStoryMob = nil
            lastCombatMobRef = nil
            lastCombatMobHP = nil
            lastProgressSig = ""
            lastProgressAt = os.clock()
            S.story.stuckSeconds = 0
            if clearSkips then
                table.clear(stuckCooldowns)
                S.story.skipCount = 0
            end
            if not S.story.enabled then
                S.story.status = "Idle"
            end
        end,
        clearSkips = function()
            table.clear(stuckCooldowns)
            S.story.skipCount = 0
            lastProgressSig = ""
            lastProgressAt = os.clock()
        end,
        getSkippedCount = function()
            local n = 0
            local now = os.clock()
            for _, exp in pairs(stuckCooldowns) do
                if exp > now then n = n + 1 end
            end
            return n
        end,
    }

    spawnLoop("AutoStory", function()
        if not S.story.enabled then
            if storyHoldingUnder then underRelease(nil) end
            if S.story.status ~= "Idle" then
                S.story.status = "Idle"
                S.story.stuckSeconds = 0
            end
            task.wait(0.35)
            return
        end
        runStoryStepOnce()
    end)
end)()

-- ============================================================================
-- AUTO FARM MISSION ENGINE (MISSIONQUEUE + MARKED TARGETS + SHARED COMBAT)
-- ============================================================================
local MissionQueue
pcall(function()
    MissionQueue = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("Client"):WaitForChild("MissionQueue"))
end)

local function clearMissionTargets()
    table.clear(S.mission.enemies)
    table.clear(S.mission.objects)
    table.clear(S.mission.zones)
    S.mission.escort = nil
end

local missionRemote = Remotes:FindFirstChild("Mission")
if missionRemote and missionRemote:IsA("RemoteEvent") then
    addConn(missionRemote.OnClientEvent:Connect(function(action, a1, a2, a3)
        if not S.live or S.unloading then return end
        if action == "Receive" then
            if type(a1) == "string" and a1 ~= "" then
                S.mission.activeName = a1
            elseif S.mission.activeName == "-" then
                S.mission.activeName = "Active Mission"
            end
        elseif action == "Mark" or action == "Billboard" then
            if typeof(a1) == "Instance" and a1.Parent then
                local kind = tostring(a2 or "Enemy")
                if kind == "Enemy" then
                    S.mission.enemies[a1] = true
                elseif kind == "Object" then
                    S.mission.objects[a1] = true
                end
            end
        elseif action == "Text" then
            if typeof(a1) == "Instance" and a1.Parent then
                local model = a1:IsA("Model") and a1 or a1:FindFirstAncestorOfClass("Model")
                if model and isMobEntity(model) then
                    S.mission.enemies[model] = true
                else
                    S.mission.objects[a1] = true
                end
            end
        elseif action == "EscortRoyalty" then
            if typeof(a1) == "Instance" and a1.Parent then
                S.mission.escort = a1
            end
        elseif action == "Zone" then
            if type(a1) == "string" and (typeof(a2) == "Vector3" or typeof(a2) == "Instance") then
                S.mission.zones[a1] = a2
            end
        elseif action == "ZoneClear" then
            if type(a1) == "string" then S.mission.zones[a1] = nil end
        elseif action == "Cleanup" then
            if S.mission.activeName ~= "-" then
                S.mission.completed = S.mission.completed + 1
            end
            S.mission.activeName = "-"
            clearMissionTargets()
        end
    end))
end

local function getActivePartyMissionFolder()
    local mf = Workspace:FindFirstChild("Missions")
    if not mf then return nil end
    local myMissionId = LocalPlayer:GetAttribute("MissionId")
    if myMissionId ~= nil then
        local direct = mf:FindFirstChild(tostring(myMissionId))
        if direct and direct:GetAttribute("Alive") ~= false then
            return direct
        end
    end
    local myPartyId = LocalPlayer:GetAttribute("PartyId")
    if not myPartyId then return nil end
    for _, folder in ipairs(mf:GetChildren()) do
        if tostring(folder:GetAttribute("PartyId")) == tostring(myPartyId) and folder:GetAttribute("Alive") ~= false then
            return folder
        end
    end
    return nil
end

local function findMissionEnemyTarget(missionPos)
    local hrp = getHRP()
    if not hrp then return nil, false end

    local best, bestDist, isDowned = nil, math.huge, false

    local function consider(inst)
        if not inst or not inst.Parent then return end
        local model = inst:IsA("Model") and inst or inst:FindFirstAncestorOfClass("Model")
        if not model or model == getChar() or Players:GetPlayerFromCharacter(model) then return end
        local hum = model:FindFirstChildOfClass("Humanoid")
        local state = model:GetAttribute("ServerState")
        if state == "Dying" then return end
        local downed = isEntityDowned(model)
        if hum and hum.Health <= 0 and not downed then return end
        local pos = getModelPosition(model)
        if not pos then return end
        local d = (pos - hrp.Position).Magnitude
        -- Prioritize downed mission enemies for Execute/Plunder completion!
        local score = downed and (d - 5000) or d
        if score < bestDist then
            bestDist = score
            best = model
            isDowned = downed
        end
    end

    -- 1. Server-marked mission enemies
    for inst in pairs(S.mission.enemies) do
        if inst and inst.Parent then
            consider(inst)
        else
            S.mission.enemies[inst] = nil
        end
    end
    if best then return best, isDowned end

    -- 2. Any entity with MissionBillboard attached or near mission position
    local ent = Workspace:FindFirstChild("Entities")
    if ent then
        for _, m in ipairs(ent:GetChildren()) do
            if isMobEntity(m) then
                local hasBill = m:FindFirstChild("MissionBillboard", true) ~= nil
                if hasBill then
                    consider(m)
                elseif missionPos then
                    if not isForeignPrivateMob(m) then
                        local pos = getModelPosition(m)
                        if pos and (pos - missionPos).Magnitude <= 160 then
                            consider(m)
                        end
                    end
                end
            end
        end
    end
    return best, isDowned
end

local function findMissionObjectTarget(missionPos)
    local hrp = getHRP()
    if not hrp then return nil, nil end

    for inst in pairs(S.mission.objects) do
        if inst and inst.Parent then
            local pos = getModelPosition(inst)
            if pos then
                local pp = inst:FindFirstChildWhichIsA("ProximityPrompt", true)
                return inst, pp
            end
        else
            S.mission.objects[inst] = nil
        end
    end

    if missionPos then
        for _, folder in ipairs({ Workspace:FindFirstChild("Missions"), Workspace:FindFirstChild("QuestProps") }) do
            if folder then
                for _, pp in ipairs(folder:GetDescendants()) do
                    if pp:IsA("ProximityPrompt") and pp.Enabled then
                        local pPos = getModelPosition(pp.Parent)
                        if pPos and (pPos - missionPos).Magnitude <= 120 then
                            return pp.Parent, pp
                        end
                    end
                end
            end
        end
    end
    return nil, nil
end

local lastMissionDispatchAt = 0
local lastMissionInteractAt = 0
local lastMissionRequeueAt = 0
local currentMissionTarget = nil

function API.DispatchMissionNow()
    local mode = (S.mission.mode == "PvP") and "PvP" or "PvE"
    if MissionQueue then
        if not LocalPlayer:GetAttribute("PartyId") and type(MissionQueue.ToggleParty) == "function" then
            pcall(MissionQueue.ToggleParty)
            task.wait(0.55)
        end
        local st = type(MissionQueue.Get) == "function" and MissionQueue.Get() or nil
        if st and (st.Busy or st.Phase == "Queued" or st.Phase == "Deployed") then
            return true
        end
        if type(MissionQueue.CanPress) == "function" then
            local can, why = MissionQueue.CanPress()
            if not can then
                S.mission.status = tostring(why or "Cannot dispatch")
                return false
            end
        end
        if type(MissionQueue.SetPosting) == "function" then
            pcall(MissionQueue.SetPosting, nil)
        end
        if type(MissionQueue.Press) == "function" then
            local ok = pcall(MissionQueue.Press, mode)
            if ok then return true end
        end
    end
    local mr = Remotes:FindFirstChild("MissionRequest")
    if mr and mr:IsA("RemoteFunction") then
        local ok, res = pcall(function() return mr:InvokeServer("Dispatch", mode, nil) end)
        return ok and res == true
    end
    return false
end

spawnLoop("AutoMission", function()
    if not S.mission.enabled or S.story.enabled or S.outpost.enabled or S.ship.enabled or S.islandBoss.enabled then
        currentMissionTarget = nil
        if S.mission.status ~= "Idle" then
            S.mission.status = "Idle"
            if not S.farm.enabled and not S.farm.autoBoss and not S.story.enabled and not S.outpost.enabled and not S.ship.enabled and not S.islandBoss.enabled then
                cancelMove()
            end
        end
        task.wait(0.35)
        return
    end

    local char = getChar()
    local hrp = getHRP(char)
    local hum = getHum(char)
    if not char or not hrp or not hum or hum.Health <= 0 then
        currentMissionTarget = nil
        S.mission.status = "Waiting for character..."
        task.wait(0.5)
        return
    end

    -- 0. Auto-Requeue if Mission Success summary screen is visible
    local objGui = LocalPlayer.PlayerGui:FindFirstChild("Objective")
    local succFrame = objGui and objGui:FindFirstChild("Success")
    if succFrame and succFrame.Visible then
        currentMissionTarget = nil
        cancelMove()
        S.mission.status = "Mission Complete -> Requeueing..."
        if os.clock() - lastMissionRequeueAt >= 2.5 then
            lastMissionRequeueAt = os.clock()
            local objRem = Remotes:FindFirstChild("Objective")
            if objRem and objRem:IsA("RemoteEvent") then
                pcall(function() objRem:FireServer("Requeue") end)
            end
        end
        task.wait(0.5)
        return
    end

    -- 1. Ensure solo party exists
    if not LocalPlayer:GetAttribute("PartyId") then
        currentMissionTarget = nil
        S.mission.status = "Creating party..."
        if MissionQueue and type(MissionQueue.ToggleParty) == "function" then
            pcall(MissionQueue.ToggleParty)
        end
        task.wait(0.8)
        return
    end

    -- 2. Check MissionQueue phase & active mission state
    local mFolder = getActivePartyMissionFolder()
    local mGui = LocalPlayer.PlayerGui:FindFirstChild("Mission")
    local qState = (MissionQueue and type(MissionQueue.Get) == "function") and MissionQueue.Get() or nil
    local hasMissionId = LocalPlayer:GetAttribute("MissionId") ~= nil
    local isActive = (mFolder ~= nil)
        or hasMissionId
        or (mGui and mGui.Enabled == true)
        or (qState and qState.Phase == "Deployed")

    if not isActive then
        currentMissionTarget = nil
        cancelMove()
        S.mission.activeName = "-"

        if qState and (qState.Phase == "Queued" or qState.Busy) then
            local sTxt = (MissionQueue and type(MissionQueue.GetSearchText) == "function")
                and select(2, pcall(MissionQueue.GetSearchText))
                or nil
            S.mission.status = (type(sTxt) == "string" and sTxt ~= "") and sTxt or "Queued / Setting out..."
            task.wait(0.5)
            return
        end

        if MissionQueue and type(MissionQueue.GetCombat) == "function" then
            local combatTxt = MissionQueue.GetCombat()
            if combatTxt then
                S.mission.status = "Waiting: " .. tostring(combatTxt)
                task.wait(0.8)
                return
            end
        end

        if qState and type(qState.Notice) == "table" and qState.Notice.Tone == "Refused" and qState.Notice.Text then
            S.mission.status = tostring(qState.Notice.Text)
            if os.clock() - lastMissionDispatchAt < 5.0 then
                task.wait(0.6)
                return
            end
        end

        if os.clock() - lastMissionDispatchAt >= 3.0 then
            lastMissionDispatchAt = os.clock()
            S.mission.status = "Dispatching " .. tostring(S.mission.mode) .. " job..."
            API.DispatchMissionNow()
        end
        task.wait(0.5)
        return
    end

    -- Active Mission Name & Position
    local mName = (mFolder and mFolder:GetAttribute("MissionName"))
        or (objGui and objGui:FindFirstChild("Root") and objGui.Root:FindFirstChild("Header") and objGui.Root.Header:FindFirstChild("Header") and objGui.Root.Header.Header.Text ~= "" and objGui.Root.Header.Header.Text)
        or (mGui and mGui:FindFirstChild("TitleLabel", true) and mGui:FindFirstChild("TitleLabel", true).Text ~= "" and mGui:FindFirstChild("TitleLabel", true).Text)
        or (S.mission.activeName ~= "-" and S.mission.activeName)
        or "Active Mission"
    S.mission.activeName = tostring(mName)

    local missionPos = mFolder and parseVector3(mFolder:GetAttribute("Position")) or nil
    if not missionPos then
        for _, z in pairs(S.mission.zones) do
            if typeof(z) == "Vector3" then missionPos = z break
            elseif typeof(z) == "Instance" then missionPos = getModelPosition(z) if missionPos then break end end
        end
    end
    if not missionPos and S.mission.escort and S.mission.escort.Parent then
        missionPos = getModelPosition(S.mission.escort)
    end

    -- Priority 1: Fight / Execute mission enemies (uses shared Position & Combat + Hybrid TP/Tween)
    local enemy, isDowned = findMissionEnemyTarget(missionPos)
    if enemy then
        local eName = enemy:GetAttribute("IngameName") or enemy:GetAttribute("MobType") or enemy.Name
        if isDowned then
            currentMissionTarget = nil
            S.mission.status = "Executing: " .. tostring(eName)
            local ePos = getModelPosition(enemy)
            if ePos then
                moveToCFrame(CFrame.new(ePos + Vector3.new(0, 2, 2)))
                if (hrp.Position - ePos).Magnitude <= 10 then
                    fireCharRemote("Execute")
                end
            end
            task.wait(0.25)
            return
        end

        S.mission.status = "Fighting: " .. tostring(eName)
        if currentMissionTarget ~= enemy or not moveState.active or not moveState.continuous then
            currentMissionTarget = enemy
            local targetMob = enemy
            followTargetGetter(function()
                if not S.mission.enabled or S.story.enabled or S.outpost.enabled or S.ship.enabled or not targetMob or not targetMob.Parent then return nil end
                return computeFarmTargetCF(targetMob)
            end)
        end
        local ePos = getModelPosition(enemy)
        if ePos and (hrp.Position - ePos).Magnitude <= ((S.farm.distance or 8) + 8) then
            executeCombatRotation(char, false)
        end
        task.wait(0.12)
        return
    end
    currentMissionTarget = nil

    -- Priority 2: Mission Object / Repair / Briefcase / Plunder prompt
    local obj, pp = findMissionObjectTarget(missionPos)
    if obj then
        local oPos = getModelPosition(obj)
        if oPos then
            S.mission.status = "Objective: " .. tostring(obj.Name)
            if (hrp.Position - oPos).Magnitude > 8 then
                moveToCFrame(CFrame.new(oPos + Vector3.new(0, 3, 2)))
            else
                if pp and pp.Enabled and (os.clock() - lastMissionInteractAt >= 0.6) then
                    lastMissionInteractAt = os.clock()
                    if type(fireproximityprompt) == "function" then
                        pcall(fireproximityprompt, pp)
                    end
                elseif not pp then
                    executeCombatRotation(char, false)
                end
            end
            task.wait(0.25)
            return
        end
    end

    -- Priority 3: Travel to Mission Zone / Escort NPC
    if missionPos then
        if (hrp.Position - missionPos).Magnitude > 14 then
            S.mission.status = "Moving -> " .. tostring(mName)
            moveToCFrame(CFrame.new(missionPos + Vector3.new(0, 6, 0)))
        else
            S.mission.status = "Holding at " .. tostring(mName)
        end
    else
        S.mission.status = "Waiting for mission marker..."
    end

    task.wait(0.3)
end)

-- ============================================================================
-- AUTO QUEST & REACH LOCATION LISTENER
-- ============================================================================
local qeRemote = Remotes:FindFirstChild("QuestEvent")
if qeRemote and qeRemote:IsA("RemoteEvent") then
    addConn(qeRemote.OnClientEvent:Connect(function(action, payload)
        if not S.live or S.unloading then return end
        if action == "SetReachLocation" and type(payload) == "table" then
            local key = tostring(payload.QuestName) .. "::" .. tostring(payload.TaskName)
            if payload.Active == false then
                S.quest.reachTargets[key] = nil
            elseif typeof(payload.Position) == "Vector3" then
                S.quest.reachTargets[key] = {
                    QuestName = payload.QuestName,
                    TaskName = payload.TaskName,
                    Position = payload.Position,
                    Radius = type(payload.Radius) == "number" and payload.Radius or 8,
                }
            end
        end
    end))
end

spawnLoop("AutoQuest", function()
    if not S.quest.autoQuest then
        task.wait(0.4)
        return
    end

    local sd = getServerData()
    local quests = sd.Quests
    local qe = Remotes:FindFirstChild("QuestEvent")
    local hrp = getHRP()

    if type(quests) == "table" and qe then
        for qName, qData in pairs(quests) do
            if type(qData) == "table" and qName ~= "CompletedQuests" and qName ~= "RepeatableCooldowns" then
                if S.quest.autoClaim and qData.Claimable then
                    pcall(function() qe:FireServer("Claim", qName) end)
                    task.wait(0.25)
                end
            end
        end
    end

    if S.quest.autoReach and qe and hrp then
        for _, rt in pairs(S.quest.reachTargets) do
            if not S.quest.autoQuest then break end
            if (hrp.Position - rt.Position).Magnitude > (rt.Radius - 1) then
                moveToCFrame(CFrame.new(rt.Position + Vector3.new(0, 3, 0)))
            else
                pcall(function() qe:FireServer("ReachedLocation", rt.QuestName, rt.TaskName) end)
            end
            break
        end
    end

    if S.quest.autoInteract and hrp and type(fireproximityprompt) == "function" then
        local mapRegions = Workspace:FindFirstChild("Map") and Workspace.Map:FindFirstChild("Regions")
        if mapRegions then
            for _, pp in ipairs(mapRegions:GetDescendants()) do
                if pp:IsA("ProximityPrompt") and pp.Enabled then
                    local pPos = getModelPosition(pp.Parent)
                    if pPos and (pPos - hrp.Position).Magnitude <= (pp.MaxActivationDistance + 4) then
                        pcall(fireproximityprompt, pp)
                    end
                end
            end
        end
    end

    task.wait(0.45)
end)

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

-- ============================================================================
-- MOVEMENT, WALKSPEED LOCK, GEPPO, NO FALL DAMAGE, FLY, GLIDE STEPPER
-- ============================================================================
local flyBV, flyBG
local function cleanupFly()
    if flyBV then pcall(function() flyBV:Destroy() end) flyBV = nil end
    if flyBG then pcall(function() flyBG:Destroy() end) flyBG = nil end
end

local function installNoFallHook()
    if S.origNamecall or type(hookmetamethod) ~= "function" then return end
    local ok, orig = pcall(function()
        local old
        old = hookmetamethod(game, "__namecall", function(self, ...)
            local method = getnamecallmethod and getnamecallmethod() or ""
            if S.live and not S.unloading and S.movement.noFallDamage and method == "FireServer" and typeof(self) == "Instance" and self.Name == "Fall" then
                return nil
            end
            return old(self, ...)
        end)
        return old
    end)
    if ok and orig then
        S.origNamecall = orig
    end
end

local function hookHumanoidLocks(char)
    if not char then return end
    local hum = char:WaitForChild("Humanoid", 10)
    if not hum then return end
    addConn(hum:GetPropertyChangedSignal("WalkSpeed"):Connect(function()
        if S.live and not S.unloading and S.movement.walkSpeedEnabled and hum.WalkSpeed ~= S.movement.walkSpeed then
            hum.WalkSpeed = S.movement.walkSpeed
        end
    end))
    addConn(hum:GetPropertyChangedSignal("JumpHeight"):Connect(function()
        if S.live and not S.unloading and S.movement.jumpHeightEnabled and hum.JumpHeight ~= S.movement.jumpHeight then
            hum.UseJumpPower = false
            hum.JumpHeight = S.movement.jumpHeight
        end
    end))
end

if LocalPlayer.Character then
    task.spawn(hookHumanoidLocks, LocalPlayer.Character)
end
addConn(LocalPlayer.CharacterAdded:Connect(function(char)
    if S.live and not S.unloading then
        task.spawn(hookHumanoidLocks, char)
    end
end))

local savedLightingProps = nil

local function setFullBrightState(enabled)
    if enabled then
        if not savedLightingProps then
            savedLightingProps = {
                Brightness = Lighting.Brightness,
                ClockTime = Lighting.ClockTime,
                FogEnd = Lighting.FogEnd,
                GlobalShadows = Lighting.GlobalShadows,
                Ambient = Lighting.Ambient,
            }
        end
        Lighting.Brightness = 2
        Lighting.ClockTime = 14
        Lighting.FogEnd = 100000
        Lighting.GlobalShadows = false
        Lighting.Ambient = Color3.fromRGB(160, 160, 165)
    elseif savedLightingProps then
        pcall(function()
            Lighting.Brightness = savedLightingProps.Brightness
            Lighting.ClockTime = savedLightingProps.ClockTime
            Lighting.FogEnd = savedLightingProps.FogEnd
            Lighting.GlobalShadows = savedLightingProps.GlobalShadows
            Lighting.Ambient = savedLightingProps.Ambient
        end)
        savedLightingProps = nil
    end
end

addConn(RunService.RenderStepped:Connect(function()
    if not S.live or S.unloading or E.FourBluesLoadEpoch ~= loadEpoch then return end
    local hum = getHum()
    if hum then
        if S.movement.walkSpeedEnabled then
            hum.WalkSpeed = S.movement.walkSpeed
        end
        if S.movement.jumpHeightEnabled then
            hum.UseJumpPower = false
            hum.JumpHeight = S.movement.jumpHeight
        end
    end
    if S.movement.infZoom then
        LocalPlayer.CameraMaxZoomDistance = 1500
    end
    local camNow = Workspace.CurrentCamera
    if camNow and S.esp.customFov then
        camNow.FieldOfView = S.esp.fovValue or 70
    end
    if S.esp.fullBright then
        if not savedLightingProps then
            setFullBrightState(true)
        else
            Lighting.Brightness = 2
            Lighting.ClockTime = 14
            Lighting.FogEnd = 100000
            Lighting.GlobalShadows = false
        end
    end
end))

addConn(RunService.Heartbeat:Connect(function(dt)
    if not S.live or S.unloading or E.FourBluesLoadEpoch ~= loadEpoch then return end
    local char = getChar()
    local hum = getHum(char)
    local hrp = getHRP(char)
    if not char or not hum or not hrp then
        cleanupFly()
        return
    end

    -- Infinite Geppo (updates actual CharacterProfile.Tags.Geppo via live EntityProfile)
    if S.movement.infGeppo then
        char:SetAttribute("GeppoMax", 99)
        local cp = getMainClientModule("ClientProfile")
        local ep = cp and cp.EntityProfile
        if ep and type(ep.SetGeppo) == "function" then
            pcall(ep.SetGeppo, ep, 99)
        end
    end

    -- No Dash Cooldown
    if S.movement.noDashCooldown then
        char:SetAttribute("DashBonus", 99)
        char:SetAttribute("Dash", 99)
        local cp = getMainClientModule("ClientProfile")
        local ep = cp and cp.EntityProfile
        if ep and type(ep.ClearCooldown) == "function" then
            pcall(ep.ClearCooldown, ep, "Dash")
        end
    end

    -- No Slow
    if S.movement.noSlow then
        char:SetAttribute("ModifierWalkSpeed", 0)
        char:SetAttribute("MultiplierWalkSpeed", 1)
        char:SetAttribute("WaterMoveMultiplier", 1)
    end

    -- Oxygen Guard
    if S.movement.oxygenGuard then
        local maxOx = tonumber(char:GetAttribute("OxygenMax")) or 30
        if (tonumber(char:GetAttribute("Oxygen")) or maxOx) < maxOx then
            char:SetAttribute("Oxygen", maxOx)
        end
        char:SetAttribute("DrowningDeath", false)
    end

    -- Anti Burn (detects Status_Burn / Status_AzureBurn / Status_AsuraBurn -> auto-roll/dash extinguish + clear burn VFX)
    if S.movement.antiBurn then
        S._antiBurn = S._antiBurn or { lastRollAt = 0, lastVfxAt = 0 }
        local isBurning = false
        for attrName, attrVal in pairs(char:GetAttributes()) do
            if type(attrName) == "string" then
                local lowName = attrName:lower()
                if attrName:sub(1, 7) == "Status_" and type(attrVal) == "string" then
                    local lowVal = attrVal:lower()
                    if lowName:find("burn", 1, true) or lowVal:find("|burn", 1, true) or lowVal:find("azureburn", 1, true) or lowVal:find("asuraburn", 1, true) then
                        isBurning = true
                        break
                    end
                elseif (lowName == "burn" or lowName == "burning" or lowName == "azureburn" or lowName == "asuraburn") and attrVal ~= nil and attrVal ~= false and attrVal ~= 0 then
                    isBurning = true
                    break
                end
            end
        end
        if isBurning then
            local now = os.clock()
            if now - S._antiBurn.lastRollAt >= 0.45 then
                S._antiBurn.lastRollAt = now
                local cp = getMainClientModule("ClientProfile")
                local ep = cp and cp.EntityProfile
                if ep and type(ep.ClearCooldown) == "function" then
                    pcall(ep.ClearCooldown, ep, "Dash")
                end
                char:SetAttribute("Dash", math.max(tonumber(char:GetAttribute("Dash")) or 0, 1))
                fireCharRemote("Dash", false)
                if not S.farm.enabled and not S.story.enabled then
                    fireCharRemote("Dodge", "S")
                end
            end
            if now - S._antiBurn.lastVfxAt >= 0.25 then
                S._antiBurn.lastVfxAt = now
                for _, d in ipairs(char:GetDescendants()) do
                    if d:IsA("Fire") then
                        pcall(function() d.Enabled = false end)
                    elseif d:IsA("ParticleEmitter") then
                        local dn = d.Name:lower()
                        if dn:find("burn", 1, true) or dn:find("flame", 1, true) or dn:find("fire", 1, true) or dn:find("ember", 1, true) then
                            pcall(function() d.Enabled = false end)
                        end
                    end
                end
            end
        end
    end

    -- No Screen Shake
    if S.movement.noScreenShake then
        char:SetAttribute("ReduceScreenShake", true)
        char:SetAttribute("ReduceMotion", true)
    end

    -- No Fall Damage
    if S.movement.noFallDamage then
        local fh = getMainClientModule("FallHandler")
        if fh and type(fh.SetFallImmunity) == "function" then
            pcall(fh.SetFallImmunity, fh, 5)
        end
    end

    -- Noclip (explicit, Glide active, or Underground Stealth Hold active)
    if S.movement.noclip or moveState.active or underHoldCF then
        setCharNoclip()
    end

    -- Underground Stealth Hold (prevents void fall while insta-looting / outpost hanging / ship under-farm)
    if underHoldCF then
        local fh = getMainClientModule("FallHandler")
        if fh and type(fh.SetFallImmunity) == "function" then
            pcall(fh.SetFallImmunity, fh, 5)
        end
        hum.AutoRotate = false
        if math.abs(underHoldCF.LookVector.Y) > 0.35 then
            hum.PlatformStand = true
            pcall(hum.SetStateEnabled, hum, Enum.HumanoidStateType.Swimming, false)
        else
            if hum.PlatformStand then hum.PlatformStand = false end
        end
        applyFarmGyro(hrp, underHoldCF)
        hrp.AssemblyLinearVelocity = Vector3.zero
        hrp.AssemblyAngularVelocity = Vector3.zero
        hrp.CFrame = underHoldCF
        return
    end

    -- Smooth CFrame Glide Stepper
    if moveState.active then
        local goalCF = moveState.getter and moveState.getter() or moveState.targetCF
        if not goalCF then
            if not moveState.continuous then
                cancelMove()
            else
                cleanupFarmGyro(false)
            end
        else
            local fh = getMainClientModule("FallHandler")
            if fh and type(fh.SetFallImmunity) == "function" then
                pcall(fh.SetFallImmunity, fh, 5)
            end
            hrp.AssemblyLinearVelocity = Vector3.zero
            hrp.AssemblyAngularVelocity = Vector3.zero

            local curPos = hrp.Position
            local goalPos = goalCF.Position
            local delta = goalPos - curPos
            local dist = delta.Magnitude
            local step = math.max(30, S.movement.tweenSpeed or 180) * math.min(dt, 0.05)

            local appliedCF
            -- Hybrid Smart Movement: Far (> tpThreshold) = Instant TP, Close (<= tpThreshold) = Smooth Tween
            if S.movement.hybridTP and dist > (S.movement.tpThreshold or 60) then
                appliedCF = goalCF
                hrp.CFrame = goalCF
                if not moveState.continuous then
                    local cb = moveState.onArrived
                    cancelMove()
                    if cb then pcall(cb) end
                end
            elseif dist <= math.max(1.8, step) then
                appliedCF = goalCF
                hrp.CFrame = goalCF
                if not moveState.continuous then
                    local cb = moveState.onArrived
                    cancelMove()
                    if cb then pcall(cb) end
                end
            else
                local nextPos = curPos + delta.Unit * step
                if moveState.continuous then
                    appliedCF = CFrame.new(nextPos) * (goalCF - goalCF.Position)
                    hrp.CFrame = appliedCF
                else
                    appliedCF = CFrame.lookAt(nextPos, Vector3.new(goalPos.X, nextPos.Y, goalPos.Z))
                    hrp.CFrame = appliedCF
                end
            end

            -- Lock character facing straight at target (overrides Humanoid upright & underwater SwimAim solver in Above/Below!)
            if moveState.continuous and appliedCF then
                hum.AutoRotate = false
                if S.farm.positionMode == "Below" or S.farm.positionMode == "Above" then
                    hum.PlatformStand = true
                    pcall(hum.SetStateEnabled, hum, Enum.HumanoidStateType.Swimming, false)
                else
                    hum.PlatformStand = false
                    pcall(hum.SetStateEnabled, hum, Enum.HumanoidStateType.Swimming, true)
                end
                applyFarmGyro(hrp, appliedCF)
            else
                cleanupFarmGyro(false)
            end
        end
    elseif farmGyro then
        cleanupFarmGyro(false)
    end

    -- Fly
    if S.movement.flyEnabled then
        local fh = getMainClientModule("FallHandler")
        if fh and type(fh.SetFallImmunity) == "function" then
            pcall(fh.SetFallImmunity, fh, 5)
        end
        if not flyBV or flyBV.Parent ~= hrp then
            cleanupFly()
            flyBV = Instance.new("BodyVelocity")
            flyBV.MaxForce = Vector3.new(1e5, 1e5, 1e5)
            flyBV.Velocity = Vector3.zero
            flyBV.Parent = hrp

            flyBG = Instance.new("BodyGyro")
            flyBG.MaxTorque = Vector3.new(1e5, 1e5, 1e5)
            flyBG.P = 9e4
            flyBG.CFrame = hrp.CFrame
            flyBG.Parent = hrp
        end
        local cam = Workspace.CurrentCamera
        local dir = Vector3.zero
        if cam then
            if UserInputService:IsKeyDown(Enum.KeyCode.W) then dir = dir + cam.CFrame.LookVector end
            if UserInputService:IsKeyDown(Enum.KeyCode.S) then dir = dir - cam.CFrame.LookVector end
            if UserInputService:IsKeyDown(Enum.KeyCode.D) then dir = dir + cam.CFrame.RightVector end
            if UserInputService:IsKeyDown(Enum.KeyCode.A) then dir = dir - cam.CFrame.RightVector end
            if UserInputService:IsKeyDown(Enum.KeyCode.Space) then dir = dir + Vector3.yAxis end
            if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) then dir = dir - Vector3.yAxis end
            flyBG.CFrame = cam.CFrame
        end
        if dir.Magnitude > 0 then
            dir = dir.Unit * (S.movement.flySpeed or 200)
        end
        flyBV.Velocity = dir
    else
        cleanupFly()
    end
end))

-- ============================================================================
-- PLAYER PROXIMITY AUTO-DISABLE & AUTO-RESUME GUARD (DEFAULT 300 STUDS)
-- ============================================================================
-- Safe features (autoParry, viewHitbox, autoEmission, autoBuso, autoKen, autoStats, ESP, etc.) stay ON.
do
    local GUARDED_FEATURES = {
        { tbl = S.farm,       key = "enabled",          toggle = "FBAutoFarm" },
        { tbl = S.farm,       key = "autoBoss",         toggle = "FBAutoBoss" },
        { tbl = S.islandBoss, key = "enabled",          toggle = "FBAutoIslandBoss" },
        { tbl = S.story,      key = "enabled",          toggle = "FBAutoStory" },
        { tbl = S.mission,    key = "enabled",          toggle = "FBAutoMission" },
        { tbl = S.outpost,    key = "enabled",          toggle = "FBAutoOutpost" },
        { tbl = S.ship,       key = "enabled",          toggle = "FBAutoShipFarm" },
        { tbl = S.world,      key = "autoHopLoot",      toggle = "FBAutoHopLoot" },
        { tbl = S.fish,       key = "enabled",          toggle = "FBAutoFish" },
        { tbl = S.quest,      key = "autoQuest",        toggle = nil },
        { tbl = S.haki,       key = "autoObsTrial",     toggle = "FBAutoObsTrial" },
        { tbl = S.haki,       key = "autoConqFarm",     toggle = "FBAutoConqFarm" },
        { tbl = S.movement,   key = "flyEnabled",       toggle = "FBFly" },
        { tbl = S.movement,   key = "walkSpeedEnabled", toggle = "FBWalkSpeedOn" },
        { tbl = S.movement,   key = "jumpHeightEnabled",toggle = "FBJumpOn" },
        { tbl = S.movement,   key = "noclip",           toggle = "FBNoclip" },
        { tbl = S.movement,   key = "clickTP",          toggle = "FBClickTP" },
        { tbl = S.movement,   key = "infGeppo",         toggle = "FBInfGeppo" },
        { tbl = S.movement,   key = "noDashCooldown",   toggle = "FBNoDashCD" },
    }

    local guardSavedSnapshot = nil

    local function hasAnyGuardedFeature()
        for _, f in ipairs(GUARDED_FEATURES) do
            if f.tbl[f.key] == true then return true end
        end
        return moveState.active or (underHoldCF ~= nil)
    end

    local function setFeatureState(f, val)
        f.tbl[f.key] = val
        if f.toggle and S.library and S.library.Toggles then
            local tog = S.library.Toggles[f.toggle]
            if tog and tog.Value ~= val then
                pcall(function() tog:SetValue(val) end)
            end
        end
    end

    local function pauseGuardedFeatures(saveSnapshot)
        if saveSnapshot then
            guardSavedSnapshot = {}
            for i, f in ipairs(GUARDED_FEATURES) do
                if f.tbl[f.key] == true then
                    guardSavedSnapshot[i] = true
                end
            end
        end
        for _, f in ipairs(GUARDED_FEATURES) do
            if f.tbl[f.key] == true then
                setFeatureState(f, false)
            end
        end
        S.farm.healingNow = false
        currentFarmTarget = nil
        currentMissionTarget = nil
        if S._fish and S._fish.cancel then pcall(S._fish.cancel) end
        if S._story and S._story.reset then pcall(S._story.reset, false) end
        if S._ship and S._ship.resetHelm then pcall(S._ship.resetHelm) end
        if S._under and S._under.release then
            pcall(S._under.release, outpostSavedReturnCF or hopSavedReturnCF)
        end
        outpostSavedReturnCF = nil
        hopSavedReturnCF = nil
        cancelMove()
        cleanupFly()
        restoreCollisions()
        local char = getChar()
        local hum = getHum(char)
        if char and hum then
            hum.WalkSpeed = tonumber(char:GetAttribute("BaseWalkSpeed")) or 16
            hum.JumpHeight = tonumber(char:GetAttribute("BaseJumpHeight")) or 7.2
        end
    end

    local function resumeGuardedFeatures()
        local snap = guardSavedSnapshot
        guardSavedSnapshot = nil
        if not snap then return false end
        local restored = 0
        for i, f in ipairs(GUARDED_FEATURES) do
            if snap[i] then
                setFeatureState(f, true)
                restored = restored + 1
            end
        end
        return restored > 0
    end

    local function getNearestOtherPlayer(maxDist)
        local hrp = getHRP()
        if not hrp then return nil, math.huge end
        local myPos = hrp.Position
        local bestPlr, bestDist = nil, math.huge
        for _, plr in ipairs(Players:GetPlayers()) do
            if plr ~= LocalPlayer and plr.Character then
                local pos = getModelPosition(plr.Character)
                if pos then
                    local d = (pos - myPos).Magnitude
                    if d <= maxDist and d < bestDist then
                        bestDist = d
                        bestPlr = plr
                    end
                end
            end
        end
        return bestPlr, bestDist
    end

    local lastGuardNotifyAt = 0
    function API.StopAllAutomations(reason)
        guardSavedSnapshot = nil
        S.safety.playerGuardPaused = false
        pauseGuardedFeatures(false)
        S.world.dealerScanning = false
        S.haki.autoEmission = false
        S.faction.autoArrestDownedPirates = false
        S.faction.autoRepeatable = false
        S.farm.instaKill = false
        if S.library and S.library.Toggles then
            if S.library.Toggles.FBInstaKill then
                pcall(function() S.library.Toggles.FBInstaKill:SetValue(false) end)
            end
            if S.library.Toggles.FBAutoEmission then
                pcall(function() S.library.Toggles.FBAutoEmission:SetValue(false) end)
            end
            if S.library.Toggles.FBMarineAutoArrest then
                pcall(function() S.library.Toggles.FBMarineAutoArrest:SetValue(false) end)
            end
            if S.library.Toggles.FBMarineAutoRepeatable then
                pcall(function() S.library.Toggles.FBMarineAutoRepeatable:SetValue(false) end)
            end
        end
        if S.window and S.window.ReportScriptHeartbeat then
            pcall(function() S.window:ReportScriptHeartbeat(reason or "Stopped") end)
        end
        if reason and S.library and (os.clock() - lastGuardNotifyAt >= 2.0) then
            lastGuardNotifyAt = os.clock()
            pcall(function() S.library:Notify(reason, 2.5) end)
        end
    end

    function API.CheckPlayerGuard()
        if not S.safety.playerGuard then
            S.safety.playerNearActive = false
            S.safety.playerNearName = nil
            S.safety.playerNearDist = nil
            if S.safety.playerGuardPaused then
                S.safety.playerGuardPaused = false
                resumeGuardedFeatures()
            end
            return false, nil, nil
        end
        local maxDist = tonumber(S.safety.playerGuardDist) or 300
        local plr, dist = getNearestOtherPlayer(maxDist)
        if plr then
            S.safety.playerNearActive = true
            S.safety.playerNearName = plr.Name
            S.safety.playerNearDist = dist
            if hasAnyGuardedFeature() then
                local isFirstPause = not S.safety.playerGuardPaused
                S.safety.playerGuardPaused = true
                pauseGuardedFeatures(isFirstPause)
                if isFirstPause and S.library and (os.clock() - lastGuardNotifyAt >= 2.0) then
                    lastGuardNotifyAt = os.clock()
                    pcall(function()
                        S.library:Notify(string.format("Paused: %s (%.0f studs)", plr.Name, dist), 2.5)
                    end)
                end
            end
            return true, plr.Name, dist
        end
        S.safety.playerNearActive = false
        S.safety.playerNearName = nil
        S.safety.playerNearDist = nil
        if S.safety.playerGuardPaused then
            S.safety.playerGuardPaused = false
            if resumeGuardedFeatures() and S.library and (os.clock() - lastGuardNotifyAt >= 2.0) then
                lastGuardNotifyAt = os.clock()
                pcall(function()
                    S.library:Notify(string.format("Resumed (clear > %d studs)", maxDist), 2.5)
                end)
            end
        end
        return false, nil, nil
    end

    local lastPlayerGuardAt = 0
    addConn(RunService.Heartbeat:Connect(function()
        if not S.live or S.unloading or E.FourBluesLoadEpoch ~= loadEpoch then return end
        local now = os.clock()
        if now - lastPlayerGuardAt < 0.15 then return end
        lastPlayerGuardAt = now
        API.CheckPlayerGuard()
    end))
end

-- ============================================================================
-- DRAWING API ESP (STREAMING-PROOF + NO 31-HIGHLIGHT LIMIT)
-- ============================================================================
local hasDrawing = type(Drawing) == "table" or type(Drawing) == "function"

S._espStyle = S._espStyle or {}
do
    local STYLE_ALIAS = {
        ["Three Sword"] = "3SS",
        ["Two Sword"] = "2SS",
        ["Fishman Karate"] = "Fishman",
        ["Auxerre's Blessing"] = "Boxing",
        ["DualGun"] = "Dual Gun",
    }
    local SKIP_ANIM_KEYS = {
        Sheathe = true, Unsheathe = true, Reload = true,
        Grip = true, Grip1 = true, Grip2 = true, GripIdle = true,
        Gripped = true, Gripped1 = true, Gripped2 = true, GrippedIdle = true,
        ClashKnockback = true, ClashKnockbackEndlag = true, ClashLoop = true,
    }
    local SKIP_SKILL_CATS = {
        Mobs = true, Mob = true, Bosses = true, Boss = true,
        Creatures = true, Creature = true, Misc = true, Core = true, Haki = true,
    }
    local STYLE_ATTRS = {
        "FightingStyle", "CombatStyle", "EquippedStyle", "Style",
        "WeaponStyle", "WeaponName", "DevilFruit", "Fruit",
    }
    local WEAPON_ATTRS = { "WeaponName", "Style", "WeaponType", "ItemName", "DisplayName" }

    local animToStyle = {}
    local animCatalogBuilt = false
    local styleCache = {}
    local lastScanAt = {}

    local function cleanStyleLabel(raw)
        if type(raw) ~= "string" then return nil end
        local s = raw:match("^%s*(.-)%s*$")
        if s == "" or s == "None" or s == "Default" then return nil end
        return STYLE_ALIAS[s] or s
    end

    local function registerStyleAnim(val, styleLabel, preferOverwrite)
        if type(val) ~= "string" and type(val) ~= "number" then return end
        local id = tostring(val):match("%d+")
        if not id or #id < 6 then return end
        if preferOverwrite or not animToStyle[id] then
            animToStyle[id] = styleLabel
        end
    end

    local function walkStyleAnims(tbl, styleName, depth)
        if type(tbl) ~= "table" or depth > 4 then return end
        for k, v in pairs(tbl) do
            local ks = tostring(k)
            if type(v) == "table" then
                walkStyleAnims(v, depth == 0 and ks or styleName, depth + 1)
            elseif not SKIP_ANIM_KEYS[ks] then
                local lbl = cleanStyleLabel(styleName)
                if lbl then
                    registerStyleAnim(v, lbl, styleName == "Boxing")
                end
            end
        end
    end

    local function walkSkillAnims(tbl, styleName, depth)
        if type(tbl) ~= "table" or depth > 4 then return end
        for k, v in pairs(tbl) do
            local ks = tostring(k)
            if depth == 0 and SKIP_SKILL_CATS[ks] then
                -- skip NPC/generic animation groups
            elseif type(v) == "table" then
                walkSkillAnims(v, depth == 0 and ks or styleName, depth + 1)
            else
                local lbl = cleanStyleLabel(styleName)
                if lbl then
                    registerStyleAnim(v, lbl, false)
                end
            end
        end
    end

    local function ensureAnimCatalog()
        if animCatalogBuilt then return end
        animCatalogBuilt = true
        pcall(function()
            local mods = ReplicatedStorage:FindFirstChild("Modules")
            local shared = mods and mods:FindFirstChild("Shared")
            local ah = shared and shared:FindFirstChild("AnimationHandler")
            local anims = (ah and ah:FindFirstChild("Animations")) or (shared and shared:FindFirstChild("Animations"))
            if anims then
                local styleMod = anims:FindFirstChild("StyleAnimations")
                if styleMod and styleMod:IsA("ModuleScript") then
                    local ok, tbl = pcall(require, styleMod)
                    if ok and type(tbl) == "table" then
                        walkStyleAnims(tbl, nil, 0)
                    end
                end
                local skillMod = anims:FindFirstChild("SkillAnimations")
                if skillMod and skillMod:IsA("ModuleScript") then
                    local ok, tbl = pcall(require, skillMod)
                    if ok and type(tbl) == "table" then
                        walkSkillAnims(tbl, nil, 0)
                    end
                end
            end
            -- Fallback: walk Animation instances directly under ReplicatedStorage.StyleAnimations / SkillAnimations
            local function walkAnimFolder(folder, isSkill)
                if not folder then return end
                for _, grp in ipairs(folder:GetChildren()) do
                    if not (isSkill and SKIP_SKILL_CATS[grp.Name]) then
                        local lbl = cleanStyleLabel(grp.Name)
                        if lbl then
                            for _, desc in ipairs(grp:GetDescendants()) do
                                if desc:IsA("Animation") and not SKIP_ANIM_KEYS[desc.Name] then
                                    registerStyleAnim(desc.AnimationId, lbl, (not isSkill) and grp.Name == "Boxing")
                                end
                            end
                        end
                    end
                end
            end
            if next(animToStyle) == nil then
                walkAnimFolder(ReplicatedStorage:FindFirstChild("StyleAnimations"), false)
                walkAnimFolder(ReplicatedStorage:FindFirstChild("SkillAnimations"), true)
            end
        end)
    end

    local function resolvePlayerStyle(plr, ch, isLive)
        if not plr then return nil end
        local uid = plr.UserId
        local now = os.clock()
        if not isLive or not ch then
            return styleCache[uid]
        end
        if lastScanAt[uid] and (now - lastScanAt[uid]) < 0.25 then
            return styleCache[uid]
        end
        lastScanAt[uid] = now
        ensureAnimCatalog()

        local found = nil
        -- 1. Live AnimationTrack lookup (exact match across all 20 styles + DF/style skills)
        local hum = ch:FindFirstChildOfClass("Humanoid")
        local animator = hum and hum:FindFirstChildOfClass("Animator")
        if animator then
            local okT, tracks = pcall(function() return animator:GetPlayingAnimationTracks() end)
            if okT and type(tracks) == "table" then
                for _, tr in ipairs(tracks) do
                    local anim = tr and tr.Animation
                    local id = anim and tostring(anim.AnimationId):match("%d+")
                    if id and animToStyle[id] then
                        found = animToStyle[id]
                        break
                    end
                end
            end
        end

        -- 2. Direct Player / Character / Weapon1 attributes
        if not found then
            for _, attr in ipairs(STYLE_ATTRS) do
                local v = ch:GetAttribute(attr) or plr:GetAttribute(attr)
                if type(v) == "string" then
                    found = cleanStyleLabel(v)
                    if found then break end
                end
            end
        end
        if not found then
            local w1 = ch:FindFirstChild("Weapon1")
            if w1 then
                for _, attr in ipairs(WEAPON_ATTRS) do
                    local v = w1:GetAttribute(attr)
                    if type(v) == "string" then
                        found = cleanStyleLabel(v)
                        if found then break end
                    end
                end
            end
        end
        -- 3. Multi-weapon model count fallback (when weapon is equipped/sheathed with no anim match yet)
        if not found and not styleCache[uid] then
            if ch:FindFirstChild("Weapon3") then
                found = "3SS"
            elseif ch:FindFirstChild("Weapon2") then
                found = "2SS"
            end
        end

        if found then
            styleCache[uid] = found
        end
        return styleCache[uid]
    end

    addConn(Players.PlayerRemoving:Connect(function(plr)
        styleCache[plr.UserId] = nil
        lastScanAt[plr.UserId] = nil
    end))

    S._espStyle.resolve = resolvePlayerStyle
    S._espStyle.cache = styleCache
    S._espStyle.animToStyle = animToStyle
end

local function clearESP()
    for key, entry in pairs(S.espDrawings) do
        for _, obj in pairs(entry) do
            pcall(function() obj:Remove() end)
        end
        S.espDrawings[key] = nil
    end
    for key, gui in pairs(S.espFallbackGuis) do
        pcall(function() gui:Destroy() end)
        S.espFallbackGuis[key] = nil
    end
end

local function getOrCreateDrawEntry(key)
    local entry = S.espDrawings[key]
    if entry then return entry end

    local txt = Drawing.new("Text")
    txt.Size = 13
    txt.Center = true
    txt.Outline = true
    txt.Font = 2
    txt.Visible = false

    local sub = Drawing.new("Text")
    sub.Size = 11
    sub.Center = true
    sub.Outline = true
    sub.Font = 2
    sub.Visible = false

    local boxOutline = Drawing.new("Square")
    boxOutline.Thickness = 3
    boxOutline.Filled = false
    boxOutline.Color = Color3.fromRGB(0, 0, 0)
    boxOutline.Transparency = 0.72
    boxOutline.Visible = false

    local box = Drawing.new("Square")
    box.Thickness = 1.4
    box.Filled = false
    box.Visible = false

    local hpBg = Drawing.new("Square")
    hpBg.Filled = true
    hpBg.Thickness = 0
    hpBg.Color = Color3.fromRGB(12, 12, 16)
    hpBg.Transparency = 0.78
    hpBg.Visible = false

    local hpFill = Drawing.new("Square")
    hpFill.Filled = true
    hpFill.Thickness = 0
    hpFill.Visible = false

    local line = Drawing.new("Line")
    line.Thickness = 1.2
    line.Transparency = 0.65
    line.Visible = false

    pcall(function()
        boxOutline.ZIndex = 1
        hpBg.ZIndex = 1
        line.ZIndex = 1
        box.ZIndex = 2
        hpFill.ZIndex = 2
        txt.ZIndex = 3
        sub.ZIndex = 3
    end)

    entry = {
        text = txt,
        subText = sub,
        boxOutline = boxOutline,
        box = box,
        hpBg = hpBg,
        hpFill = hpFill,
        line = line,
    }
    S.espDrawings[key] = entry
    return entry
end

local function hideDrawEntry(entry)
    entry.text.Visible = false
    entry.subText.Visible = false
    entry.boxOutline.Visible = false
    entry.box.Visible = false
    entry.hpBg.Visible = false
    entry.hpFill.Visible = false
    entry.line.Visible = false
end

addConn(RunService.RenderStepped:Connect(function()
    if not S.live or S.unloading or E.FourBluesLoadEpoch ~= loadEpoch then return end
    local anyOn = S.esp.mobs or S.esp.players or S.esp.fruits or S.esp.chests or S.esp.npcs
    if not anyOn then
        if next(S.espDrawings) ~= nil or next(S.espFallbackGuis) ~= nil then
            clearESP()
        end
        return
    end
    if not hasDrawing then return end

    local cam = Workspace.CurrentCamera
    if not cam then return end
    local vp = cam.ViewportSize
    local myPos = getModelPosition(getChar()) or cam.CFrame.Position
    local maxD = tonumber(S.esp.maxDistance) or 15000

    local activeKeys = {}

    local function fmtDist(d)
        if d >= 1000 then
            return string.format("%.1fkm", d / 1000)
        end
        return string.format("%dm", math.floor(d + 0.5))
    end

    local function hpColor(frac)
        frac = math.clamp(frac, 0, 1)
        if frac > 0.5 then
            local t = (frac - 0.5) * 2
            return Color3.fromRGB(math.floor(255 * (1 - t) + 80 * t), math.floor(215 * (1 - t) + 235 * t), math.floor(70 * (1 - t) + 120 * t))
        end
        local t = frac * 2
        return Color3.fromRGB(255, math.floor(72 * (1 - t) + 215 * t), math.floor(78 * (1 - t) + 70 * t))
    end

    local function renderTarget(key, pos, labelText, color, showBox, subLabel, subColor, hpFrac, allowTracer)
        local dist = (pos - myPos).Magnitude
        if dist > maxD then return end
        activeKeys[key] = true
        local entry = getOrCreateDrawEntry(key)

        if showBox then
            local midV, midOn = cam:WorldToViewportPoint(pos)
            if not midOn or midV.Z <= 0 then
                hideDrawEntry(entry)
                return
            end
            local topV = cam:WorldToViewportPoint(pos + Vector3.new(0, 3.0, 0))
            local botV = cam:WorldToViewportPoint(pos - Vector3.new(0, 3.1, 0))
            local h = math.clamp(math.abs(botV.Y - topV.Y), 14, 240)
            local w = math.clamp(h * 0.56, 10, 140)
            local bx = midV.X - w * 0.5
            local by = math.min(topV.Y, botV.Y)

            entry.text.Position = Vector2.new(midV.X, by - 16)
            entry.text.Text = labelText
            entry.text.Color = color
            entry.text.Visible = true

            if S.esp.boxes then
                entry.boxOutline.Size = Vector2.new(w, h)
                entry.boxOutline.Position = Vector2.new(bx, by)
                entry.boxOutline.Visible = true
                entry.box.Size = Vector2.new(w, h)
                entry.box.Position = Vector2.new(bx, by)
                entry.box.Color = color
                entry.box.Visible = true
            else
                entry.boxOutline.Visible = false
                entry.box.Visible = false
            end

            if S.esp.healthBar and type(hpFrac) == "number" and h >= 16 then
                local f = math.clamp(hpFrac, 0, 1)
                local barX = bx - 5
                local fillH = math.max(1, h * f)
                entry.hpBg.Size = Vector2.new(3, h + 2)
                entry.hpBg.Position = Vector2.new(barX - 1, by - 1)
                entry.hpBg.Visible = true
                entry.hpFill.Size = Vector2.new(1.5, fillH)
                entry.hpFill.Position = Vector2.new(barX, by + (h - fillH))
                entry.hpFill.Color = hpColor(f)
                entry.hpFill.Visible = true
            else
                entry.hpBg.Visible = false
                entry.hpFill.Visible = false
            end

            if subLabel and subLabel ~= "" then
                entry.subText.Position = Vector2.new(midV.X, by + h + 2)
                entry.subText.Text = subLabel
                entry.subText.Color = subColor or Color3.fromRGB(205, 212, 224)
                entry.subText.Visible = true
            else
                entry.subText.Visible = false
            end

            if S.esp.tracers and allowTracer ~= false then
                entry.line.From = Vector2.new(vp.X * 0.5, vp.Y)
                entry.line.To = Vector2.new(midV.X, by + h)
                entry.line.Color = color
                entry.line.Visible = true
            else
                entry.line.Visible = false
            end
        else
            local screenPos, onScreen = cam:WorldToViewportPoint(pos + Vector3.new(0, 2.2, 0))
            if not onScreen or screenPos.Z <= 0 then
                hideDrawEntry(entry)
                return
            end

            entry.text.Position = Vector2.new(screenPos.X, screenPos.Y - 14)
            entry.text.Text = labelText
            entry.text.Color = color
            entry.text.Visible = true

            if subLabel and subLabel ~= "" then
                entry.subText.Position = Vector2.new(screenPos.X, screenPos.Y)
                entry.subText.Text = subLabel
                entry.subText.Color = subColor or Color3.fromRGB(165, 178, 198)
                entry.subText.Visible = true
            else
                entry.subText.Visible = false
            end

            entry.boxOutline.Visible = false
            entry.box.Visible = false
            entry.hpBg.Visible = false
            entry.hpFill.Visible = false

            if S.esp.tracers and allowTracer ~= false then
                entry.line.From = Vector2.new(vp.X * 0.5, vp.Y)
                entry.line.To = Vector2.new(screenPos.X, screenPos.Y)
                entry.line.Color = color
                entry.line.Visible = true
            else
                entry.line.Visible = false
            end
        end
    end

    if S.esp.players then
        local myLv = tonumber(LocalPlayer:GetAttribute("Level")) or 0
        local activeChams = {}
        local chamCount = 0
        for _, plr in ipairs(Players:GetPlayers()) do
            if plr ~= LocalPlayer and plr.Character then
                local ch = plr.Character
                local livePart = ch:FindFirstChild("HumanoidRootPart")
                    or ch:FindFirstChild("Head")
                    or ch:FindFirstChild("UpperTorso")
                    or ch:FindFirstChild("Torso")
                local isLive = livePart ~= nil and livePart:IsA("BasePart")
                local pos = nil
                if isLive then
                    pos = livePart.Position
                    if S._radar then
                        S._radar.lastPos = S._radar.lastPos or {}
                        S._radar.lastPos[plr.UserId] = pos
                    end
                elseif S.esp.playersFar then
                    local okP, piv = pcall(function() return ch:GetPivot().Position end)
                    local inMenu = okP and typeof(piv) == "Vector3"
                        and (math.abs(piv.X) >= 45000 or math.abs(piv.Y) >= 45000 or math.abs(piv.Z) >= 45000)
                    if not inMenu then
                        if okP and typeof(piv) == "Vector3" and piv.Magnitude > 2 then
                            pos = piv
                        elseif S._radar and S._radar.lastPos and S._radar.lastPos[plr.UserId] then
                            pos = S._radar.lastPos[plr.UserId]
                        end
                    end
                end
                if pos then
                    local hum = ch:FindFirstChildOfClass("Humanoid")
                    local hpFrac = (hum and hum.MaxHealth > 0) and (hum.Health / hum.MaxHealth) or nil
                    local hpTxt = hum and string.format("%d/%d", math.floor(hum.Health), math.floor(hum.MaxHealth)) or "?"
                    local dist = (pos - myPos).Magnitude
                    local lvl = tonumber(plr:GetAttribute("Level") or ch:GetAttribute("Level"))
                    local isKO = (hum and hum.Health <= 0) or ch:GetAttribute("ServerState") == "Unconscious"
                    local isStaff = S.safety.alertedStaff[plr.UserId] == true
                    local isPeer = lvl and myLv > 0 and lvl >= (myLv - 8)
                    local lvTxt = lvl and string.format(" · Lv.%d", lvl) or ""
                    if isLive then
                        local color = isStaff and Color3.fromRGB(255, 70, 90)
                            or (isKO and Color3.fromRGB(155, 160, 170)
                            or (isPeer and Color3.fromRGB(255, 208, 72) or Color3.fromRGB(95, 205, 255)))
                        local tag = isStaff and "[STAFF] " or (isKO and "[KO] " or "")
                        local topLbl = string.format("%s%s%s · %s", tag, plr.Name, lvTxt, fmtDist(dist))
                        local subLbl
                        if S.esp.advancedPlayers then
                            local styleTxt = (S._espStyle and S._espStyle.resolve) and S._espStyle.resolve(plr, ch, true) or nil
                            local p = math.floor(tonumber(ch:GetAttribute("Posture")) or 0)
                            local pm = math.floor(tonumber(ch:GetAttribute("PostureMax")) or 0)
                            if styleTxt then
                                subLbl = string.format("HP %s · %s · P %d/%d", hpTxt, styleTxt, p, pm)
                            else
                                subLbl = string.format("HP %s · P %d/%d", hpTxt, p, pm)
                            end
                        else
                            subLbl = "HP " .. hpTxt
                        end
                        renderTarget(plr, pos, topLbl, color, true, subLbl, Color3.fromRGB(210, 218, 230), hpFrac, true)

                        if S.esp.playerChams and chamCount < 25 then
                            local cKey = "cham_" .. tostring(plr.UserId)
                            activeChams[cKey] = true
                            chamCount = chamCount + 1
                            local hl = S.espFallbackGuis[cKey]
                            if not hl or not hl.Parent or hl.Adornee ~= ch then
                                if hl then pcall(function() hl:Destroy() end) end
                                local newHl = Instance.new("Highlight")
                                newHl.Name = "BeverlyPlayerCham"
                                newHl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
                                newHl.FillTransparency = 0.72
                                newHl.OutlineTransparency = 0.12
                                newHl.Adornee = ch
                                newHl.Parent = ch
                                S.espFallbackGuis[cKey] = newHl
                                hl = newHl
                            end
                            hl.FillColor = color
                            hl.OutlineColor = color
                            hl.Enabled = true
                        end
                    elseif dist <= maxD then
                        local isl = (S._radar and S._radar.getIslandName) and S._radar.getIslandName(pos) or nil
                        local islTxt = (isl and isl ~= "" and isl ~= "Unknown Sea") and ("@ " .. isl .. " · ") or ""
                        local cachedStyle = (S._espStyle and S._espStyle.resolve) and S._espStyle.resolve(plr, ch, false) or nil
                        local styleTag = cachedStyle and (" · " .. cachedStyle) or ""
                        local farColor = isStaff and Color3.fromRGB(255, 95, 110) or Color3.fromRGB(178, 194, 218)
                        local tag = isStaff and "[STAFF] " or "[FAR] "
                        local topLbl = string.format("%s%s%s%s", tag, plr.Name, lvTxt, styleTag)
                        local subLbl = string.format("%s~%s", islTxt, fmtDist(dist))
                        renderTarget(plr, pos, topLbl, farColor, false, subLbl, Color3.fromRGB(132, 148, 172), nil, false)
                    end
                end
            end
        end
        for k, obj in pairs(S.espFallbackGuis) do
            if type(k) == "string" and k:sub(1, 5) == "cham_" and not activeChams[k] then
                pcall(function() obj:Destroy() end)
                S.espFallbackGuis[k] = nil
            end
        end
    else
        for k, obj in pairs(S.espFallbackGuis) do
            if type(k) == "string" and k:sub(1, 5) == "cham_" then
                pcall(function() obj:Destroy() end)
                S.espFallbackGuis[k] = nil
            end
        end
    end

    if S.esp.mobs then
        local ent = Workspace:FindFirstChild("Entities")
        if ent then
            for _, m in ipairs(ent:GetChildren()) do
                if isMobEntity(m) and isEntityAlive(m) then
                    local pos = getModelPosition(m)
                    if pos then
                        local hum = m:FindFirstChildOfClass("Humanoid")
                        local hpFrac = (hum and hum.MaxHealth > 0) and (hum.Health / hum.MaxHealth) or nil
                        local hpTxt = hum and string.format("%d/%d", math.floor(hum.Health), math.floor(hum.MaxHealth)) or "?"
                        local lvl = m:GetAttribute("MobLevel")
                        local isPriv = m:GetAttribute("QuestPrivateOwnerId") == LocalPlayer.UserId
                        local isBoss = m:GetAttribute("BossFatigueMax") ~= nil
                        local color = isPriv and Color3.fromRGB(255, 220, 85)
                            or (isBoss and Color3.fromRGB(255, 130, 50) or Color3.fromRGB(255, 95, 95))
                        local dist = (pos - myPos).Magnitude
                        local displayName = m:GetAttribute("IngameName") or m:GetAttribute("MobType") or m.Name
                        local tag = isBoss and "[BOSS] " or ""
                        local topLbl = string.format("%s%s%s · %s", tag, tostring(displayName), lvl and (" · Lv." .. tostring(lvl)) or "", fmtDist(dist))
                        renderTarget(m, pos, topLbl, color, true, "HP " .. hpTxt, Color3.fromRGB(215, 210, 210), hpFrac, true)
                    end
                end
            end
        end
    end

    if S.esp.fruits then
        local seenFruitESP = {}
        local wf = Workspace:FindFirstChild("WorldFruits")
        if wf then
            for _, f in ipairs(wf:GetChildren()) do
                local isDF = (S._fruitNotifier and S._fruitNotifier.isDevilFruit) and S._fruitNotifier.isDevilFruit(f:GetAttribute("FruitName") or f.Name, f, "WorldFruit")
                if isDF then
                    local pos = getModelPosition(f)
                    if pos then
                        seenFruitESP[f] = true
                        local dist = (pos - myPos).Magnitude
                        local fname = tostring(f:GetAttribute("FruitName") or f.Name)
                        renderTarget(f, pos, "[DEVIL FRUIT] " .. fname, Color3.fromRGB(180, 125, 255), false, fmtDist(dist), Color3.fromRGB(215, 190, 255), nil, true)
                    end
                end
            end
        end
        for key, rec in pairs(S.fruitNotifier.activeFruits) do
            if type(rec) == "table" and typeof(rec.pos) == "Vector3" and (not rec.inst or not seenFruitESP[rec.inst]) then
                local dist = (rec.pos - myPos).Magnitude
                local tag = rec.name or "Devil Fruit"
                local isl = rec.island and ("@ " .. rec.island .. " · ") or ""
                renderTarget(rec.inst or key, rec.pos, "[DEVIL FRUIT] " .. tag, Color3.fromRGB(190, 130, 255), false, isl .. fmtDist(dist), Color3.fromRGB(215, 190, 255), nil, false)
            end
        end
    end

    if S.esp.chests then
        for _, c in ipairs(getManagedChests()) do
            local pos = getModelPosition(c)
            if pos then
                local dist = (pos - myPos).Magnitude
                local rarity = tostring(c:GetAttribute("ChestRarity") or "Common")
                local col = CHEST_RARITY_COLORS[rarity] or Color3.fromRGB(255, 200, 65)
                local subLbl = nil
                if S.esp.chestItems then
                    local names = {}
                    for _, it in ipairs(getChestLootItems(c)) do
                        local rn = it:GetAttribute("RewardName") or it:GetAttribute("DisplayName") or it.Name
                        table.insert(names, tostring(rn))
                        if #names >= 2 then break end
                    end
                    if #names > 0 then
                        subLbl = table.concat(names, ", ")
                    end
                end
                renderTarget(c, pos, string.format("[%s] · %s", rarity, fmtDist(dist)), col, false, subLbl, Color3.fromRGB(215, 215, 220), nil, false)
            end
        end
    end

    if S.esp.npcs then
        local regions = Workspace:FindFirstChild("Map") and Workspace.Map:FindFirstChild("Regions")
        if regions then
            for _, r in ipairs(regions:GetChildren()) do
                local pp = r:FindFirstChild("ProximityPrompts")
                local qn = pp and pp:FindFirstChild("QuestNPCs")
                if qn then
                    for _, npc in ipairs(qn:GetChildren()) do
                        local pos = getModelPosition(npc)
                        if pos and (pos - myPos).Magnitude <= 1200 then
                            local dist = (pos - myPos).Magnitude
                            renderTarget(npc, pos, string.format("[NPC] %s · %s", npc.Name, fmtDist(dist)), Color3.fromRGB(185, 175, 255), false, nil, nil, nil, false)
                        end
                    end
                end
            end
        end
    end

    for key, entry in pairs(S.espDrawings) do
        if not activeKeys[key] then
            for _, obj in pairs(entry) do
                pcall(function() obj:Remove() end)
            end
            S.espDrawings[key] = nil
        end
    end
end))

-- ============================================================================
-- AUTO FISHING ENGINE (AUTO EQUIP, AUTO BAIT/BUY, INSTANT HOOK, PERFECT CATCH)
-- ============================================================================
local FISH_TIER_NAMES = { "Common", "Rare", "Epic", "Legendary", "Mythic" }
local FISH_TIER_MAP = {
    ["All (Common+)"] = 1,
    ["Rare+"] = 2,
    ["Epic+"] = 3,
    ["Legendary+"] = 4,
    ["Mythic Only"] = 5,
}
local FISH_ROD_PRIORITY = {
    "Iron-Banded Fishing Rod",
    "Bamboo Fishing Rod",
    "Wooden Fishing Rod",
}
local FISH_BAIT_ORDER = {
    "Worm Bait",
    "Minnow Lure",
    "Bloodworms",
    "Shrimp Bits",
    "Cut Squid",
}
local GOA_FISHERMAN_POS = Vector3.new(-1170.5, 19.3, -1600.4)
local FISHERMAN_SPOTS = {
    Vector3.new(-1170.5, 19.3, -1600.4), -- Goa Kingdom
    Vector3.new(-5505.0, 12.5, -5805.0), -- Arlong Park
    Vector3.new(5548.0, 16.0, 1250.0),   -- Loguetown
    Vector3.new(-4697.8, 15.2, 6296.5),  -- Alabasta
}

local function resolveNearestFishermanPos()
    local hrp = getHRP()
    local myPos = hrp and hrp.Position or GOA_FISHERMAN_POS
    local bestPos, bestDist = GOA_FISHERMAN_POS, math.huge
    local regions = Workspace:FindFirstChild("Map") and Workspace.Map:FindFirstChild("Regions")
    if regions then
        for _, r in ipairs(regions:GetChildren()) do
            local pp = r:FindFirstChild("ProximityPrompts")
            local st = pp and pp:FindFirstChild("Stores")
            local fm = st and st:FindFirstChild("Fisherman")
            local pos = fm and getModelPosition(fm)
            if pos then
                local d = (pos - myPos).Magnitude
                if d < bestDist then
                    bestDist = d
                    bestPos = pos
                end
            end
        end
    end
    for _, pos in ipairs(FISHERMAN_SPOTS) do
        local d = (pos - myPos).Magnitude
        if d < bestDist then
            bestDist = d
            bestPos = pos
        end
    end
    return bestPos
end

local fishReelingActive = false
local fishReelStartedAt = 0
local fishLastReelToken = nil
local fishLastBiteHookAt = 0
local fishCastSentAt = 0
local fishLastBaitSynced = nil
local fishLastBaitBuyAt = 0

local function getFishingModule()
    local pg = LocalPlayer:FindFirstChild("PlayerGui")
    local mg = pg and pg:FindFirstChild("MainGui")
    local fm = mg and mg:FindFirstChild("Fishing")
    if fm and fm:IsA("ModuleScript") then
        local ok, res = pcall(require, fm)
        if ok and type(res) == "table" then return res end
    end
    return nil
end

local function getFishingReachModule()
    local mods = ReplicatedStorage:FindFirstChild("Modules")
    local sh = mods and mods:FindFirstChild("Shared")
    local fr = sh and sh:FindFirstChild("FishingReach")
    if fr and fr:IsA("ModuleScript") then
        local ok, res = pcall(require, fr)
        if ok and type(res) == "table" then return res end
    end
    return nil
end

local function findOwnedFishingRod()
    local inv = ClientData and ClientData.Inventory
    if not inv or type(inv.Items) ~= "table" then return nil, nil end
    local onToolbar = {}
    if type(inv.Toolbar) == "table" then
        for _, id in pairs(inv.Toolbar) do
            if type(id) == "string" then onToolbar[id] = true end
        end
    end
    for _, wantName in ipairs(FISH_ROD_PRIORITY) do
        for id, item in pairs(inv.Items) do
            if type(item) == "table" and item.Name == wantName and onToolbar[id] then
                return id, wantName
            end
        end
    end
    for _, wantName in ipairs(FISH_ROD_PRIORITY) do
        for id, item in pairs(inv.Items) do
            if type(item) == "table" and item.Name == wantName then
                return id, wantName
            end
        end
    end
    for id, item in pairs(inv.Items) do
        if type(item) == "table" and type(item.Name) == "string" and item.Name:sub(-11) == "Fishing Rod" then
            return id, item.Name
        end
    end
    return nil, nil
end

local function isFishingRodEquipped(char)
    if not char then return false end
    local eq = char:GetAttribute("Equipped")
    if type(eq) ~= "string" then return false end
    if eq:sub(-11) == "Fishing Rod" then return true end
    local inv = ClientData and ClientData.Inventory
    local item = inv and inv.Items and inv.Items[eq]
    return type(item) == "table" and type(item.Name) == "string" and item.Name:sub(-11) == "Fishing Rod"
end

local function equipFishingRod(char)
    if isFishingRodEquipped(char) then return true end
    local rodId, rodName = findOwnedFishingRod()
    if not rodId then return false, "No Fishing Rod" end
    fireCharRemote("Toolbar", "Equip", rodId, false, nil, false, false)
    local deadline = os.clock() + 0.65
    while os.clock() < deadline do
        if isFishingRodEquipped(char) then
            local fm = getFishingModule()
            if fm and type(fm.Open) == "function" and type(fm.IsOpen) == "function" and not fm.IsOpen() then
                pcall(fm.Open)
            end
            return true, rodName
        end
        task.wait(0.05)
    end
    return isFishingRodEquipped(char), rodName
end

local function collectInventoryBait(preferredType)
    local inv = ClientData and ClientData.Inventory
    if not inv or type(inv.Items) ~= "table" then return nil, 0, nil end
    local groups = {}
    for uuid, item in pairs(inv.Items) do
        if type(item) == "table" and item.Name == "Fish Bait" and type(item.MetaData) == "table" then
            local bt = item.MetaData.BaitType
            if type(bt) == "string" and bt ~= "" then
                if not groups[bt] then
                    groups[bt] = { UUID = {}, Item = item }
                end
                table.insert(groups[bt].UUID, uuid)
            end
        end
    end
    if preferredType and preferredType ~= "" and preferredType ~= "Any (Auto)" then
        local g = groups[preferredType]
        if g and #g.UUID > 0 then
            return g, #g.UUID, preferredType
        end
    end
    for _, bt in ipairs(FISH_BAIT_ORDER) do
        local g = groups[bt]
        if g and #g.UUID > 0 then
            return g, #g.UUID, bt
        end
    end
    for bt, g in pairs(groups) do
        if #g.UUID > 0 then
            return g, #g.UUID, bt
        end
    end
    return nil, 0, nil
end

local function buyFishingBaitBatch(preferredBait, batchCount)
    local sr = Remotes:FindFirstChild("StoreRequest")
    if not sr or not sr:IsA("RemoteFunction") then return 0, "NoStore" end
    batchCount = math.clamp(math.floor(tonumber(batchCount) or 10), 1, 20)

    local candidates = {}
    if preferredBait and preferredBait ~= "" and preferredBait ~= "Any (Auto)" then
        table.insert(candidates, preferredBait)
    else
        for _, bt in ipairs(FISH_BAIT_ORDER) do
            table.insert(candidates, bt)
        end
    end

    local bought = 0
    local lastReason = "NoneRemaining"
    local hrp = getHRP()
    local savedCF = hrp and hrp.CFrame or nil
    local movedForStore = false

    local function invokeBuy(name)
        local ok, res, extra = pcall(function()
            return sr:InvokeServer("Fisherman", name)
        end)
        if not ok then return "Error", tostring(res) end
        return tostring(res), extra
    end

    local function moveToFishermanCounter()
        if movedForStore then return end
        movedForStore = true
        local fPos = resolveNearestFishermanPos()
        moveToCFrame(CFrame.new(fPos + Vector3.new(0, 1.5, 3)), true)
        task.wait(0.3)
    end

    for _, baitName in ipairs(candidates) do
        if bought >= batchCount or not S.live or S.unloading or not S.fish.enabled then break end
        while bought < batchCount and S.live and not S.unloading and S.fish.enabled do
            local res = invokeBuy(baitName)
            if res == "TooFar" then
                moveToFishermanCounter()
                res = invokeBuy(baitName)
            end
            if res == "Success" then
                bought = bought + 1
                lastReason = "Success"
                task.wait(0.1)
            elseif res == "NoneRemaining" then
                lastReason = "NoneRemaining"
                break -- try next bait type in stock
            else
                lastReason = res
                break
            end
        end
    end

    if movedForStore and savedCF and getHRP() then
        task.wait(0.15)
        moveToCFrame(savedCF, true)
        task.wait(0.25)
    end
    return bought, lastReason
end

local function syncFishingBait(forceSync)
    local fe = Remotes:FindFirstChild("FishingEvent")
    if not fe or not fe:IsA("RemoteEvent") then return false, 0, nil end
    local payload, count, bt = collectInventoryBait(S.fish.baitType)
    if not payload and S.fish.autoBuyBait and (os.clock() - fishLastBaitBuyAt >= 3.0) then
        fishLastBaitBuyAt = os.clock()
        S.fish.status = "Buying bait..."
        local bought, reason = buyFishingBaitBatch(S.fish.baitType, S.fish.buyBatch)
        if bought > 0 then
            task.wait(0.35)
            payload, count, bt = collectInventoryBait(S.fish.baitType)
            forceSync = true
            local fm = getFishingModule()
            if fm and type(fm.Close) == "function" and type(fm.Open) == "function" then
                pcall(fm.Close)
                task.wait(0.05)
                pcall(fm.Open)
            end
        elseif reason == "NoneRemaining" then
            local sd = ReplicatedStorage:FindFirstChild("ShopData")
            local fmData = sd and sd:FindFirstChild("Fisherman")
            local rotAt = fmData and tonumber(fmData:GetAttribute("RotatesAt"))
            if rotAt then
                local rem = math.max(1, math.ceil(rotAt - Workspace:GetServerTimeNow()))
                S.fish.status = string.format("Shop restock in %ds...", rem)
            else
                S.fish.status = "Bait sold out (waiting restock)"
            end
        end
    end
    if not payload then return false, 0, nil end

    local sig = tostring(bt) .. ":" .. tostring(payload.UUID[1]) .. ":" .. tostring(count)
    if forceSync or fishLastBaitSynced ~= sig then
        fishLastBaitSynced = sig
        pcall(function() fe:FireServer("Bait", payload) end)
    end
    return true, count, bt
end

local function ensureFacingWater(char)
    local fr = getFishingReachModule()
    if not fr or type(fr.ResolveCastTarget) ~= "function" then return true end
    local ok, target = pcall(fr.ResolveCastTarget, char)
    if ok and target ~= nil then return true end
    if not S.fish.autoFaceWater then return false end

    local hrp = getHRP(char)
    if not hrp then return false end
    local basePos = hrp.Position
    for step = 1, 8 do
        local yaw = math.rad(step * 45)
        hrp.CFrame = CFrame.new(basePos) * CFrame.Angles(0, yaw, 0)
        local okT, tgt = pcall(fr.ResolveCastTarget, char)
        if okT and tgt ~= nil then
            return true
        end
    end
    return false
end

local function fireFishingRodClick()
    fireCharRemote("Toolbar", "Attack", true, false, false)
    task.wait(0.06)
    fireCharRemote("Toolbar", "M1", false)
end

-- Event-driven reel solver (handles FishingEvent.OnClientEvent directly)
S._fishState = {
    tierMinDelay = { [1] = 3.25, [2] = 4.25, [3] = 4.25, [4] = 4.25, [5] = 4.85 },
    stuckReelSince = nil,
    lastToken = nil,
    lastTier = 1,
}

local fishingRemote = Remotes:FindFirstChild("FishingEvent")
if fishingRemote and fishingRemote:IsA("RemoteEvent") then
    addConn(fishingRemote.OnClientEvent:Connect(function(active, _rodModel, meta, token)
        if not S.live or S.unloading then return end
        if active == true and token ~= nil then
            S._fishState.lastToken = token
            S._fishState.lastTier = math.clamp(math.floor(tonumber(type(meta) == "table" and meta.Tier) or 1), 1, 5)
        elseif active == false then
            fishReelingActive = false
            S._fishState.stuckReelSince = nil
            return
        end
        if not S.fish.enabled then return end
        if active ~= true or token == nil then return end
        if token == fishLastReelToken then return end
        fishLastReelToken = token
        fishReelingActive = true
        fishReelStartedAt = os.clock()
        S._fishState.stuckReelSince = nil

        local tier = S._fishState.lastTier
        local tierName = FISH_TIER_NAMES[tier] or ("Tier " .. tostring(tier))
        S.fish.lastTier = tierName

        -- Close the local minigame loop on the next frame so it cannot race and fire an Escape packet at 3.0s
        task.defer(function()
            local fm = getFishingModule()
            if fm and type(fm.Update) == "function" then
                pcall(fm.Update, false)
            end
        end)

        task.spawn(function()
            local minTier = tonumber(S.fish.minTier) or 1
            if tier < minTier then
                S.fish.status = "Skipping " .. tierName
                task.wait(0.25)
                if S.live and not S.unloading and S.fish.enabled then
                    pcall(function() fishingRemote:FireServer(false, 0, token) end)
                    S.fish.skipped = S.fish.skipped + 1
                end
                task.wait(0.35)
                fishReelingActive = false
                return
            end

            -- Per-tier minimum reel duration aligned with MainGui.Fishing Gain rates (T1=0.2, T2-4=1/6, T5=1/6.5)
            local tierMin = S._fishState.tierMinDelay[tier] or 4.25
            local waitSec = math.max(tierMin, tonumber(S.fish.catchDelay) or 3.15)
            S.fish.status = string.format("Reeling %s (%.1fs)...", tierName, waitSec)
            local deadline = os.clock() + waitSec
            while os.clock() < deadline do
                if not S.live or S.unloading or not S.fish.enabled then
                    fishReelingActive = false
                    return
                end
                local c = getChar()
                if not c or c:GetAttribute("FishingReeling") ~= true then
                    fishReelingActive = false
                    return
                end
                task.wait(0.05)
            end

            -- Closed-loop catch submit with automatic retry if server rejects early timing / lag
            local quality = S.fish.perfectCatch and 1 or (0.88 + math.random() * 0.11)
            local caughtConfirmed = false
            for attempt = 1, 5 do
                if not S.live or S.unloading or not S.fish.enabled then
                    fishReelingActive = false
                    return
                end
                local c = getChar()
                if not c or c:GetAttribute("FishingReeling") ~= true then
                    caughtConfirmed = true
                    break
                end
                if attempt > 1 then
                    S.fish.status = string.format("Reeling %s (retry %d/5)...", tierName, attempt)
                end
                pcall(function()
                    fishingRemote:FireServer(true, quality, token)
                end)
                local tAck = os.clock()
                while os.clock() - tAck < 1.15 do
                    if not S.live or S.unloading or not S.fish.enabled then
                        fishReelingActive = false
                        return
                    end
                    local cc = getChar()
                    if not cc or cc:GetAttribute("FishingReeling") ~= true then
                        caughtConfirmed = true
                        break
                    end
                    task.wait(0.08)
                end
                if caughtConfirmed then break end
            end

            if caughtConfirmed then
                S.fish.caught = S.fish.caught + 1
                S.fish.status = string.format("Caught %s (#%d)", tierName, S.fish.caught)
                task.wait(0.35)
            else
                -- Server rejected/expired token -> cleanly cancel & unstick reel
                S.fish.status = "Reel timeout — resetting..."
                pcall(function() fishingRemote:FireServer(false, 0, token) end)
                local fm = getFishingModule()
                if fm and type(fm.Update) == "function" then pcall(fm.Update, false) end
                task.wait(0.45)
            end
            fishReelingActive = false
        end)
    end))
end

-- Instant Bite attribute watcher for zero missed bites
local function attachAutoFishBiteWatcher(char)
    if not char then return end
    addConn(char:GetAttributeChangedSignal("FishingBite"):Connect(function()
        if not S.live or S.unloading or not S.fish.enabled then return end
        if char:GetAttribute("FishingBite") == true and not char:GetAttribute("FishingReeling") then
            local now = os.clock()
            if now - fishLastBiteHookAt < 0.35 then return end
            fishLastBiteHookAt = now
            S.fish.status = "Bite! Hooking..."
            task.spawn(function()
                task.wait(0.1)
                if S.live and not S.unloading and S.fish.enabled and char:GetAttribute("FishingBite") == true then
                    fireFishingRodClick()
                end
            end)
        end
    end))
end
if LocalPlayer.Character then attachAutoFishBiteWatcher(LocalPlayer.Character) end
addConn(LocalPlayer.CharacterAdded:Connect(attachAutoFishBiteWatcher))

spawnLoop("AutoFish", function()
    if not S.fish.enabled then
        if S.fish.status ~= "Idle" then
            S.fish.status = "Idle"
        end
        fishReelingActive = false
        S._fishState.stuckReelSince = nil
        task.wait(0.3)
        return
    end

    local char = getChar()
    local hrp = getHRP(char)
    local hum = getHum(char)
    if not char or not hrp or not hum or hum.Health <= 0 then
        S.fish.status = "Waiting character..."
        task.wait(0.6)
        return
    end

    -- Safety watchdog if active reel solver stalls > 15s
    if fishReelingActive and (os.clock() - fishReelStartedAt > 15) then
        fishReelingActive = false
        local tok = S._fishState.lastToken or fishLastReelToken
        if fishingRemote and tok ~= nil then
            pcall(function() fishingRemote:FireServer(false, 0, tok) end)
        end
        local fm = getFishingModule()
        if fm and type(fm.Update) == "function" then pcall(fm.Update, false) end
    end

    -- 1. Ensure Fishing Rod is equipped
    if S.fish.autoEquipRod and not isFishingRodEquipped(char) then
        S.fish.status = "Equipping rod..."
        local okRod, rodMsg = equipFishingRod(char)
        if not okRod then
            S.fish.status = rodMsg or "Equip Fishing Rod!"
            task.wait(1.5)
            return
        end
        fishLastBaitSynced = nil
        task.wait(0.25)
    end

    -- 2. Handle active fishing states (with automatic stuck-reel recovery!)
    if fishReelingActive then
        S._fishState.stuckReelSince = nil
        task.wait(0.15)
        return
    end

    if char:GetAttribute("FishingReeling") == true then
        local now = os.clock()
        if not S._fishState.stuckReelSince then
            S._fishState.stuckReelSince = now
            -- If we already captured a token (e.g. AutoFish toggled on mid-reel), finish it after safe delay
            local tok = S._fishState.lastToken or fishLastReelToken
            if fishingRemote and tok ~= nil then
                S.fish.status = "Finishing active reel..."
                local quality = S.fish.perfectCatch and 1 or 0.92
                pcall(function() fishingRemote:FireServer(true, quality, tok) end)
                task.wait(0.8)
                if char.Parent and char:GetAttribute("FishingReeling") ~= true then
                    S._fishState.stuckReelSince = nil
                    return
                end
            end
        end

        local stuckFor = now - (S._fishState.stuckReelSince or now)
        if stuckFor >= 4.0 then
            S.fish.status = "Recovering stuck reel..."
            local tok = S._fishState.lastToken or fishLastReelToken
            if fishingRemote and tok ~= nil then
                local quality = S.fish.perfectCatch and 1 or 0.92
                pcall(function() fishingRemote:FireServer(true, quality, tok) end)
                task.wait(0.5)
                if char.Parent and char:GetAttribute("FishingReeling") == true then
                    pcall(function() fishingRemote:FireServer(false, 0, tok) end)
                end
            end
            local fm = getFishingModule()
            if fm and type(fm.Update) == "function" then pcall(fm.Update, false) end
            -- Last resort if server still holds FishingReeling (e.g. reloaded mid-reel with lost token): unequip rod to reset server state
            if char.Parent and char:GetAttribute("FishingReeling") == true and stuckFor >= 7.0 then
                pcall(function() fireCharRemote("Toolbar", "Unequip") end)
                task.wait(0.35)
                pcall(fireFishingRodClick)
                S._fishState.stuckReelSince = now - 2.0
            end
            task.wait(0.6)
            return
        end

        S.fish.status = string.format("Waiting reel clear (%.0fs)...", stuckFor)
        task.wait(0.25)
        return
    else
        S._fishState.stuckReelSince = nil
    end

    if char:GetAttribute("FishingBite") == true then
        if os.clock() - fishLastBiteHookAt >= 0.4 then
            fishLastBiteHookAt = os.clock()
            S.fish.status = "Bite! Hooking..."
            fireFishingRodClick()
        end
        task.wait(0.2)
        return
    end

    if char:GetAttribute("Fishing") == true then
        local inWater = char:GetAttribute("FishingBobInWater") == true
        S.fish.status = inWater and "Waiting for bite..." or "Casting line..."
        -- Recover if cast failed to land in water after 6 seconds
        if not inWater and fishCastSentAt > 0 and (os.clock() - fishCastSentAt > 6.5) then
            fishCastSentAt = os.clock()
            fireFishingRodClick()
            task.wait(0.6)
        else
            task.wait(0.15)
        end
        return
    end

    -- 3. Idle -> Verify bait (auto-buy if enabled), verify water facing, then cast
    local hasBait, baitCount, baitName = syncFishingBait(false)
    if not hasBait then
        if not S.fish.status:find("restock") and not S.fish.status:find("sold out") then
            S.fish.status = "Out of bait!"
        end
        task.wait(2.0)
        return
    end

    if not ensureFacingWater(char) then
        S.fish.status = "No water nearby (go to dock)"
        task.wait(1.5)
        return
    end

    S.fish.status = string.format("Casting (%s x%d)...", tostring(baitName or "Bait"), tonumber(baitCount) or 0)
    fishCastSentAt = os.clock()
    fireFishingRodClick()
    task.wait(0.9)
end)

S._fish = {
    cancel = function()
        fishReelingActive = false
        local tok = fishLastReelToken
        fishLastReelToken = nil
        local char = getChar()
        if char and char:GetAttribute("FishingReeling") == true and fishingRemote and tok ~= nil then
            pcall(function() fishingRemote:FireServer(false, 0, tok) end)
        elseif char and char:GetAttribute("Fishing") == true then
            pcall(fireFishingRodClick)
        end
        local fm = getFishingModule()
        if fm and type(fm.Update) == "function" then
            pcall(fm.Update, false)
        end
    end,
}

-- ============================================================================
-- AUTO OBSERVATION HAKI (REACT ORB MINIGAME + OBSERVATION TRIAL SPOT DODGE)
-- ============================================================================
local obsOrbLastDist = setmetatable({}, { __mode = "k" })
local obsOrbLastTime = setmetatable({}, { __mode = "k" })
local obsOrbHandled = setmetatable({}, { __mode = "k" })
local obsLastTrialDodgeAt = 0

local function getOneWayPingSec()
    local ok, ms = pcall(function()
        local statsSvc = game:GetService("Stats")
        local item = statsSvc and statsSvc.Network and statsSvc.Network.ServerStatsItem and statsSvc.Network.ServerStatsItem["Data Ping"]
        return item and tonumber(item:GetValue()) or 0
    end)
    if ok and type(ms) == "number" and ms > 0 then
        return math.clamp((ms / 1000) * 0.5, 0, 0.25)
    end
    return 0.04
end

local function isBlueEvadeOrb(part)
    if not part or not part:IsA("BasePart") then return true end
    local c = part.Color
    -- Blue orb = RGB(78, 97, 207) [Evadeable -> SpotDodge G]
    -- Gold orb = RGB(199, 169, 105) [Parryable -> Block F]
    return c.B >= c.R
end

local BladeStopMod
pcall(function()
    BladeStopMod = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("Client"):WaitForChild("BladeStop"))
end)

local StyleLessonStopsMod
pcall(function()
    StyleLessonStopsMod = require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("Client"):WaitForChild("StyleLessonStops"))
end)

local VirtualInputManager
pcall(function()
    VirtualInputManager = game:GetService("VirtualInputManager")
end)

local HttpService = game:GetService("HttpService")
local obsLastStopKey = nil
local obsLastStopAnsweredAt = 0

local function fireObsEvade(char)
    fireCharRemote("Dodge", "S")
    S.haki.obsDodged = S.haki.obsDodged + 1
    -- If Dodge("S") didn't enter Dodging (e.g. Spot Dodge not yet unlocked or on cooldown), instant Dash(false) fallback
    task.delay(0.04, function()
        if not S.live or S.unloading then return end
        local c = char or getChar()
        if c and c:GetAttribute("ServerState") ~= "Dodging" then
            fireCharRemote("Dash", false)
        end
    end)
end

local function triggerActionKeyAndRemote(actionName)
    if actionName == "Block" then
        fireCharRemote("Block", true)
        S.haki.obsParried = S.haki.obsParried + 1
        task.delay(0.16, function()
            if S.live and not S.unloading then fireCharRemote("Block", false) end
        end)
    elseif actionName == "Emission" then
        fireCharRemote("Emission")
        S.haki.obsDodged = S.haki.obsDodged + 1
    else
        fireObsEvade(getChar())
    end
end

-- Auto-answer InitiationEvent ReactNow prompts (TutorialReactInput)
local initiationRemote = Remotes:FindFirstChild("InitiationEvent")
if initiationRemote and initiationRemote:IsA("RemoteEvent") then
    addConn(initiationRemote.OnClientEvent:Connect(function(evName, _promptText, _dur, actionName, token, isPassive)
        if not S.live or S.unloading or not S.haki.autoObsTrial then return end
        if evName ~= "ReactNow" then return end
        if isPassive or type(actionName) ~= "string" or actionName == "" or type(token) ~= "string" or token == "" then return end
        task.delay(0.1, function()
            if not S.live or S.unloading or not S.haki.autoObsTrial then return end
            pcall(function()
                initiationRemote:FireServer("TutorialReactInput", actionName, token)
            end)
            if BladeStopMod and type(BladeStopMod.Answer) == "function" then
                pcall(BladeStopMod.Answer)
            end
            triggerActionKeyAndRemote(actionName)
        end)
    end))
end

addConn(RunService.Heartbeat:Connect(function()
    if not S.live or S.unloading or not S.haki.autoObsTrial then return end
    local char = getChar()
    local hrp = getHRP(char)
    if not hrp then return end

    local now = os.clock()

    -- 0. StyleLesson guided time-stop (unfreeze BladeStop cleanly WITHOUT wasting Dodge/Dash cooldown while orb is still far away!)
    local stopActive = false
    if StyleLessonStopsMod and type(StyleLessonStopsMod.Active) == "function" then
        local okA, resA = pcall(StyleLessonStopsMod.Active)
        if okA and resA then stopActive = true end
    end
    if not stopActive and BladeStopMod and type(BladeStopMod.Active) == "function" then
        local okB, resB = pcall(BladeStopMod.Active)
        if okB and resB then stopActive = true end
    end

    if stopActive and (now - obsLastStopAnsweredAt >= 0.8) then
        obsLastStopAnsweredAt = now
        local guideIdx = 1
        local rawSL = LocalPlayer:GetAttribute("StyleLesson")
        if type(rawSL) == "string" and rawSL ~= "" then
            local okJ, dec = pcall(HttpService.JSONDecode, HttpService, rawSL)
            if okJ and type(dec) == "table" and type(dec.Guide) == "table" and tonumber(dec.Guide.Index) then
                guideIdx = tonumber(dec.Guide.Index)
            end
        end
        local slRem = Remotes:FindFirstChild("StyleLessonEvent")
        if slRem and slRem:IsA("RemoteEvent") then
            pcall(function() slRem:FireServer("Answer", guideIdx) end)
        end
        if BladeStopMod then
            if type(BladeStopMod.Answer) == "function" then pcall(BladeStopMod.Answer) end
            if type(BladeStopMod.End) == "function" then pcall(BladeStopMod.End) end
        end
    end

    local myPos = hrp.Position

    -- 1. Live ReactProjectile orb minigame (Blue = Evade/SpotDodge G, Gold = Parry F)
    local pv = Workspace:FindFirstChild("PROJECTILE_VISUALS")
    if pv then
        local leadSec = ((tonumber(S.haki.obsLeadMs) or 130) / 1000) + getOneWayPingSec()
        for _, folder in ipairs(pv:GetChildren()) do
            if not obsOrbHandled[folder] and folder.Name:find("ReactProjectile", 1, true) then
                local part = folder:IsA("BasePart") and folder or folder:FindFirstChild("React Projectile") or folder:FindFirstChildWhichIsA("BasePart", true)
                if part and part:IsA("BasePart") then
                    local dist = (part.Position - myPos).Magnitude
                    if dist <= 32 then
                        local prevDist = obsOrbLastDist[folder]
                        local prevT = obsOrbLastTime[folder]
                        obsOrbLastDist[folder] = dist
                        obsOrbLastTime[folder] = now

                        local closingSpeed = 15
                        if prevDist and prevT and (now - prevT) > 0.001 then
                            closingSpeed = (prevDist - dist) / (now - prevT)
                        end

                        -- Verified sweet spot: orb moves 15 studs/s, Dodging window ~0.31s, client visual lags ~1 RTT (~1 stud) -> fire at ~4.0 studs
                        if closingSpeed > 2.5 or dist <= 4.1 then
                            local effSpeed = math.clamp(closingSpeed, 12, 45)
                            local hitRadius = 1.6
                            local tti = math.max(0, (dist - hitRadius) / effSpeed)
                            if tti <= leadSec or dist <= 4.1 then
                                obsOrbHandled[folder] = true
                                if isBlueEvadeOrb(part) then
                                    fireObsEvade(char)
                                else
                                    fireCharRemote("Block", true)
                                    S.haki.obsParried = S.haki.obsParried + 1
                                    task.delay(0.16, function()
                                        if S.live and not S.unloading then
                                            fireCharRemote("Block", false)
                                        end
                                    end)
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    -- 2. Observation Awakening / Advancement Trial Spot Dodge (Mob telegraphs + PvP/Mob melee swings)
    local obsTrialLive = LocalPlayer:GetAttribute("HakiObservationTrialActive") == true
    if not obsTrialLive and S._hakiHud and S._hakiHud.getSnapshot then
        local sp = S._hakiHud.getSnapshot()
        if type(sp) == "table" and type(sp.ActiveTrial) == "table" and sp.ActiveTrial.HakiType == "Observation" then
            obsTrialLive = true
        end
    end
    if obsTrialLive and (now - obsLastTrialDodgeAt >= 0.5) then
        local srvNow = Workspace:GetServerTimeNow()
        local dodgedThisTick = false

        -- 2a. Mob explicit telegraph flash (highest accuracy)
        for _, part in ipairs(CollectionService:GetTagged("Mob")) do
            if part:IsA("BasePart") and (part.Position - myPos).Magnitude <= 30 then
                local mob = part.Parent
                local flashAt = mob and mob:GetAttribute("TelegraphFlashAt")
                local activeUntil = mob and mob:GetAttribute("TelegraphActiveUntil")
                if type(flashAt) == "number" and type(activeUntil) == "number" then
                    if srvNow >= (flashAt - 0.08) and srvNow < activeUntil then
                        obsLastTrialDodgeAt = now
                        fireCharRemote("Dodge", "S")
                        S.haki.obsDodged = S.haki.obsDodged + 1
                        dodgedThisTick = true
                        break
                    end
                end
            end
        end

        -- 2b. Melee swing timing (Players + Mobs without TelegraphFlashAt)
        if not dodgedThisTick then
            S.haki._obsSwings = S.haki._obsSwings or setmetatable({}, { __mode = "k" })
            local swings = S.haki._obsSwings
            local pingSec = getOneWayPingSec()

            local function checkAttacker(model, maxDist)
                if not model or model == char then return false end
                local aHrp = model:FindFirstChild("HumanoidRootPart")
                if not aHrp or not aHrp:IsA("BasePart") then return false end
                local toMe = myPos - aHrp.Position
                local dist = toMe.Magnitude
                if dist > maxDist then
                    swings[model] = nil
                    return false
                end
                local st = model:GetAttribute("ServerState")
                if st ~= "Attacking" and st ~= "CriticalAttacking" and st ~= "Skill" then
                    swings[model] = nil
                    return false
                end
                -- Must be close or facing us
                if dist > 9 and toMe.Magnitude > 0.1 then
                    local dot = aHrp.CFrame.LookVector:Dot(toMe.Unit)
                    if dot < 0.2 then return false end
                end
                local rec = swings[model]
                if not rec or rec.st ~= st then
                    rec = { st = st, startedAt = now, fired = false }
                    swings[model] = rec
                end
                if rec.fired then return false end
                local windup = (st == "Attacking") and 0.12 or 0.24
                local targetDelay = math.max(0.03, windup - pingSec)
                if (now - rec.startedAt) >= targetDelay then
                    rec.fired = true
                    obsLastTrialDodgeAt = now
                    fireCharRemote("Dodge", "S")
                    S.haki.obsDodged = S.haki.obsDodged + 1
                    return true
                end
                return false
            end

            for _, plr in ipairs(Players:GetPlayers()) do
                if plr ~= LocalPlayer and plr.Character and checkAttacker(plr.Character, 15) then
                    dodgedThisTick = true
                    break
                end
            end
            if not dodgedThisTick then
                local ent = Workspace:FindFirstChild("Entities")
                if ent then
                    for _, m in ipairs(ent:GetChildren()) do
                        if isMobEntity(m) and isEntityAlive(m) and checkAttacker(m, 14) then
                            break
                        end
                    end
                end
            end
        end
    end
end))

-- ============================================================================
-- AUTO EMISSION (AUTO M2 EMISSION ON HEAVY / M1 SWINGS)
-- ============================================================================
local function attachAutoEmissionWatcher(char)
    if not char then return end
    local emissionGen = 0
    local function isEmissionState(st)
        return st == "Attacking" or st == "CriticalAttacking" or st == "Skill" or st == "Scoping"
    end
    local function startEmissionPulse()
        emissionGen = emissionGen + 1
        local myGen = emissionGen
        task.spawn(function()
            while S.live and not S.unloading and S.haki.autoEmission and emissionGen == myGen do
                local st = char:GetAttribute("ServerState")
                if not isEmissionState(st) then break end
                fireCharRemote("Emission")
                task.wait(0.07)
            end
        end)
    end
    addConn(char:GetAttributeChangedSignal("ServerState"):Connect(function()
        if not S.live or S.unloading or not S.haki.autoEmission then return end
        if isEmissionState(char:GetAttribute("ServerState")) then
            startEmissionPulse()
        end
    end))
    if S.live and not S.unloading and S.haki.autoEmission and isEmissionState(char:GetAttribute("ServerState")) then
        startEmissionPulse()
    end
end
if LocalPlayer.Character then attachAutoEmissionWatcher(LocalPlayer.Character) end
addConn(LocalPlayer.CharacterAdded:Connect(attachAutoEmissionWatcher))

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

-- ============================================================================
-- BEVERLYLIB UI BUILDER (v2.0.0 CLEAN SEPARATED SIDEBAR ARCHITECTURE)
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
        library:Notify("Found Dorran Pith on " .. tostring(regionName) .. "!", 4)
        pcall(function()
            local sm = require(LocalPlayer.PlayerGui.MainGui.Store)
            if sm and type(sm.Open) == "function" then sm.Open("FruitDealer") end
        end)
    end

    -- Live Watcher: alert immediately whenever Dorran Pith streams in near you!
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
                        library:Notify("Dorran Pith (Fruit Dealer) spotted on " .. tostring(regName) .. "! Click TP -> Fruit Dealer.", 6)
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
            library:Notify("Stopped Fruit Dealer scan.", 2)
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

        -- Check recently spotted spot first if within 90s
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

        -- Build deduplicated zero-gap grid: known docks/shores FIRST, then full 680-stud Corners grid per island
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

        -- Pass 1: high-probability spots (Dorran default Goa spot + main island docks/towns/yards)
        addGridPoint("Goa Kingdom", Vector3.new(-1905, 45, 160))
        addGridPoint("Armament Island", Vector3.new(-4838, 435, 11294))
        addGridPoint("Observation Island", Vector3.new(1186, 600, 8983))
        for _, hi in ipairs(HOP_ISLANDS) do
            local rn = hi.name:gsub("%s*%b()", "")
            addGridPoint(rn, hi.pos + Vector3.new(0, 30, 0))
        end

        -- Pass 2: full Corners bounding box per island (680-stud step matches 512-stud StreamingTargetRadius with zero gaps)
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

        library:Notify(string.format("Scanning %d points across 12 islands (proper streaming dwell; click again to stop)...", #grid), 4)

        local lastRegionName = nil
        local rayParams = RaycastParams.new()
        rayParams.FilterType = Enum.RaycastFilterType.Exclude
        local myChar = getChar()
        rayParams.FilterDescendantsInstances = myChar and { myChar } or {}

        for idx, cell in ipairs(grid) do
            if not S.live or S.unloading or not S.world.dealerScanning then break end
            local isNewIsland = (cell.name ~= lastRegionName)
            lastRegionName = cell.name
            -- Non-blocking streaming hint (never freezes even over empty sea/sky)
            task.spawn(function()
                pcall(LocalPlayer.RequestStreamAroundAsync, LocalPlayer, cell.pos)
            end)
            setUnderHold(CFrame.new(cell.pos))

            -- Proper streaming dwell: 1.25s on new island jump, 0.70s on same-island land, 0.40s if pure empty ocean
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
                local rFolder = regMap[cell.name]
                local ppFolder = rFolder and rFolder:FindFirstChild("ProximityPrompts")
                local streamedCount = ppFolder and #ppFolder:GetDescendants() or 0
                S.world.dealerStatus = string.format("Scan %s (%d/%d | %d loaded)", cell.name, idx, #grid, streamedCount)
            end
        end

        S.world.dealerScanning = false
        if pos then
            landFacingDealer(pos, mdl, regionName)
        else
            releaseUnderHoldSafely(savedCF)
            library:Notify("Dorran Pith not currently landed on any shore (roaming / between stops).", 4)
        end
    end

    local function getActiveStatusLine()
        if S.farm.healingNow then
            return "Heal In Sky..."
        elseif S.ship.enabled then
            return "Ship: " .. tostring(S.ship.status)
        elseif S.islandBoss.enabled then
            return "Island Boss: " .. tostring(S.islandBoss.status)
        elseif S.fish.enabled then
            return "Fish: " .. tostring(S.fish.status)
        elseif S.outpost.enabled then
            return "Outpost: " .. tostring(S.outpost.status)
        elseif S.story.enabled then
            return "Story: " .. tostring(S.story.status)
        elseif S.mission.enabled then
            return "Mission: " .. tostring(S.mission.status)
        elseif S.world.autoHopLoot then
            return "Loot: " .. tostring(S.world.hopStatus)
        elseif S.farm.autoBoss then
            return "Boss: " .. tostring(S.farm.specificBoss)
        elseif S.farm.enabled then
            return "Farm: " .. tostring(S.farm.mode)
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
        FooterLeft = "RightShift: Menu   Ctrl+K: Search",
        FooterRight = "v" .. S.version,
        Size = UDim2.fromOffset(780, 515),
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
    -- SIDEBAR CATEGORIES (CLEAN SINGLE-PURPOSE TABS)
    -- ========================================================================
    S._factionUI = {}
    local catFarm = window:AddCategory("Auto Farm")
    do
        local factionTab = catFarm:AddTab("Faction Mode", "shield", "Pirate / Marine mode switcher, rank & Haki gate tracker, arrest & requisition tools")
        local facLeft = factionTab:AddGroupbox({ Side = "Left", Name = "Faction Mode & Progress", IconName = "compass" })
        S._factionUI.header = facLeft:AddLabel("Mode: Auto | Account: - | Tags: 0", true)
        facLeft:AddDropdown("FBFactionMode", {
            Text = "Active Script Mode",
            Values = { "Auto (Detect)", "Marine", "Pirate" },
            Default = S.faction.mode,
            Tooltip = "Auto detects your account faction. Switch manually to Marine or Pirate mode anytime.",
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
        facLeft:AddButton("Marine Mode", function()
            API.ApplyFactionPreset("Marine")
        end):AddButton("Pirate Mode", function()
            API.ApplyFactionPreset("Pirate")
        end)
        facLeft:AddButton("Auto-Detect Account Faction", function()
            API.ApplyFactionPreset("Auto (Detect)")
        end)
        facLeft:AddDivider("Live Faction Tracker")
        S._factionUI.prog = facLeft:AddLabel("Loading faction telemetry...", true)
        S._factionUI.hakiGate = facLeft:AddLabel("Haki Gate: -", true)

        local marineRight = factionTab:AddGroupbox({ Side = "Right", Name = "Marine Mode Controls", IconName = "shield-check" })
        marineRight:AddToggle("FBMarineSkipFriendly", {
            Text = "Skip Friendly Marine NPCs",
            Default = true,
            Tooltip = "In Marine Mode, skips NPCs tagged Faction = Marine (patrols/guards) in Auto Farm, Story & Ship fallback scans.",
            Callback = function(v)
                S.faction.skipFriendlyMarineMobs = v
                currentFarmTarget = nil
            end,
        })
        marineRight:AddToggle("FBMarinePrioPirate", {
            Text = "Prioritize Pirate NPCs",
            Default = true,
            Tooltip = "Gives Pirate NPCs targeting priority in Auto Farm to speed up Pirate NPC Eliminations for Marine promotions.",
            Callback = function(v)
                S.faction.prioritizePirateMobs = v
                currentFarmTarget = nil
            end,
        })
        marineRight:AddToggle("FBMarineMisconductGuard", {
            Text = "Misconduct Guard (Clean Record)",
            Default = true,
            Tooltip = "Blocks Auto-Execute/Grip on friendly Marine players (-1,500 Merit) and low-level players (-750 Merit).",
            Callback = function(v) S.faction.marineMisconductGuard = v end,
        })
        marineRight:AddToggle("FBMarineTakedownJail", {
            Text = "Marine Takedown = Jail (Arrest)",
            Default = LocalPlayer:GetAttribute("MarineTakedownJail") ~= false,
            Tooltip = "Syncs the game's Marine Takedowns setting: ON = Jail (counts toward Pirate Player Arrests), OFF = Grip.",
            Callback = function(v)
                S._faction.syncTakedownSetting(v)
            end,
        })
        marineRight:AddToggle("FBMarineAutoArrest", {
            Text = "Auto Arrest Downed Pirates",
            Default = false,
            Tooltip = "In Marine Mode, automatically arrests/jails nearby downed Pirate players (within 14 studs) when Jail mode is ON.",
            Callback = function(v) S.faction.autoArrestDownedPirates = v end,
        })
        marineRight:AddToggle("FBMarineAutoRepeatable", {
            Text = "Auto Repeatable Commissions",
            Default = false,
            Tooltip = "Automatically accepts, completes, and claims Goa/Shells repeatable commissions (Rocxerre, Helena, Miro, Tomas) for Marine promotions & Merit.",
            Callback = function(v)
                S.faction.autoRepeatable = v
                if not v then S.faction.repeatableStatus = "Idle" end
                syncWindowStatus()
            end,
        })
        S._factionUI.commStatus = marineRight:AddLabel("Commissions: Idle | Claimed: 0", true)
        marineRight:AddDivider("Marine Quick Actions")
        marineRight:AddButton("Claim Requisition Crate", function()
            task.spawn(API.ClaimRequisitionNow)
        end):AddButton("Report Bounty Tags", function()
            task.spawn(function() API.TurnInBountyTagsNow("Marine") end)
        end)
        marineRight:AddButton("TP -> Marine Outpost", function()
            moveToCFrame(CFrame.new(Vector3.new(-2634, 24, 4130)), true)
            library:Notify("TP -> Marine Outpost", 2)
        end):AddButton("TP -> Captain Smoker", function()
            moveToCFrame(CFrame.new(Vector3.new(5903, 32, 851)), true)
            library:Notify("TP -> Loguetown (Captain Smoker)", 2)
        end)

        local pirateRight = factionTab:AddGroupbox({ Side = "Right", Name = "Pirate Mode Controls", IconName = "skull" })
        pirateRight:AddToggle("FBPiratePrioMarine", {
            Text = "Prioritize Marine NPCs",
            Default = false,
            Tooltip = "In Pirate Mode, prioritizes Marine NPCs in Auto Farm.",
            Callback = function(v)
                S.faction.prioritizeMarineMobs = v
                currentFarmTarget = nil
            end,
        })
        pirateRight:AddDivider("Pirate Quick Actions")
        pirateRight:AddButton("Cash In Bounty Tags", function()
            task.spawn(function() API.TurnInBountyTagsNow("Pirate") end)
        end):AddButton("TP -> Cutlass Yara", function()
            moveToCFrame(CFrame.new(Vector3.new(-2122, 22, 18)), true)
            library:Notify("TP -> Cutlass Yara (Goa Kingdom)", 2)
        end)
        pirateRight:AddButton("TP -> Hunt Order Board", function()
            task.spawn(function()
                if S._ship and S._ship.glideToDock then
                    S._ship.glideToDock(function() return S.live and not S.unloading end)
                else
                    moveToCFrame(CFrame.new(Vector3.new(6546, 20, 1092)), true)
                end
                library:Notify("TP -> Loguetown Harbour Hunt Board", 2)
            end)
        end):AddButton("TP -> Nana Sorae", function()
            moveToCFrame(CFrame.new(Vector3.new(-7746, 24, 738)), true)
            library:Notify("TP -> Shells Town (Skypiean Master)", 2)
        end)
    end
    local mobTab = catFarm:AddTab("Mob & Boss", "swords", "Mob & Boss farming, positioning & sky heal")
    local questTab = catFarm:AddTab("Quests & Outpost", "flag", "Main Story, Missions & Outpost capture")
    local shipTab = catFarm:AddTab("Ship Farm", "ship", "Auto Ship Hunt, sailing, boarding, under-farm & chest loot")
    local fishTab = catFarm:AddTab("Fishing", "anchor", "Auto Fish, bait shop & dock spot")

    local catCombat = window:AddCategory("Combat & Haki")
    local parryTab = catCombat:AddTab("Parry & Defense", "shield", "Auto Parry, Dodge & QTE")
    local lockTab = catCombat:AddTab("Lock-On", "crosshair", "Camera Lock, Character Face, Silent Skill Aim & Target Selector")
    local hakiTab = catCombat:AddTab("Haki & Stats", "flame", "Buso, Ken, Emission, Obs Orb & Stats")

    local catWorld = window:AddCategory("World & Visuals")
    local lootTab = catWorld:AddTab("Loot & Dealer", "gem", "Chest & Fruit sweep and Fruit Dealer")
    local tpTab = catWorld:AddTab("Teleports", "map-pin", "Fast Travel, Islands, NPCs & Haki Masters")
    local espTab = catWorld:AddTab("ESP & Camera", "eye", "Player, Mob, Chest, Fruit ESP & Lighting")

    local catPlayer = window:AddCategory("Player & Safety")
    local moveTab = catPlayer:AddTab("Movement & QOL", "wind", "Movement mods, survival & travel speed")
    local safeTab = catPlayer:AddTab("Safety & Server", "shield-check", "Staff alerts, retreat, server hop & webhooks")

    local catSys = window:AddCategory("System")
    local settingsTab = catSys:AddTab("Settings", "settings", "Configs, themes, codes & account telemetry")

    -- ========================================================================
    -- 1. MOB & BOSS FARM
    -- ========================================================================
    local mobBox = mobTab:AddGroupbox({ Side = "Left", Name = "Mob Farm", IconName = "zap" })
    local lblAutoLive = mobBox:AddLabel("Status: Idle", true)
    mobBox:AddToggle("FBAutoFarm", {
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
    }):AddKeyPicker("FBAutoFarmKey", {
        Default = "None",
        Mode = "Toggle",
        SyncToggleState = true,
        Text = "Auto Farm Mob",
    })
    mobBox:AddDropdown("FBFarmMode", {
        Text = "Mob Mode",
        Values = { "Nearest Mob", "Quest Target", "Specific Mob", "Bosses Only" },
        Default = "Nearest Mob",
        Callback = function(v)
            S.farm.mode = v
            currentFarmTarget = nil
        end,
    })
    local mobDrop = mobBox:AddDropdown("FBSpecificMob", {
        Text = "Specific Mob",
        Values = getAvailableMobTypes(),
        Default = 1,
        Searchable = true,
        Callback = function(v)
            S.farm.specificMob = v
            currentFarmTarget = nil
        end,
    })
    mobBox:AddDropdown("FBFarmPos", {
        Text = "Position Mode",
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
        Text = "Farm Range (1500=All)",
        Default = 50,
        Min = 25,
        Max = 1500,
        Rounding = 0,
        Compact = true,
        Suffix = " studs",
        Callback = function(v)
            S.farm.maxRange = v
            currentFarmTarget = nil
        end,
    })

    local bossBox = mobTab:AddGroupbox({ Side = "Right", Name = "Boss & Combat", IconName = "swords" })
    bossBox:AddToggle("FBAutoBoss", {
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
    local bossDrop = bossBox:AddDropdown("FBSpecificBoss", {
        Text = "Boss Target",
        Values = getAvailableBosses(),
        Default = "Any Nearest Boss",
        Searchable = true,
        Callback = function(v)
            S.farm.specificBoss = v
            currentFarmTarget = nil
        end,
    })
    bossBox:AddToggle("FBBossHop", {
        Text = "Auto Hop When No Boss",
        Default = false,
        Callback = function(v) S.farm.bossServerHop = v end,
    })
    bossBox:AddToggle("FBHealSky", {
        Text = "Heal In Sky",
        Default = false,
        Callback = function(v)
            S.farm.healInSky = v
            if not v then S.farm.healingNow = false end
        end,
    })
    bossBox:AddSlider("FBHealPct", {
        Text = "Heal Below HP%",
        Default = 35,
        Min = 10,
        Max = 75,
        Rounding = 0,
        Compact = true,
        Suffix = "%",
        Callback = function(v) S.farm.healThreshold = v end,
    })
    bossBox:AddDivider("Combat Actions")
    bossBox:AddToggle("FBAutoM1", {
        Text = "Auto M1",
        Default = true,
        Callback = function(v) S.farm.autoM1 = v end,
    })
    bossBox:AddToggle("FBFastM1", {
        Text = "Fast M1 (Zero-Gap)",
        Default = true,
        Tooltip = "Removes M1 client wait and chains the next swing the instant ServerState returns to Idle (speeds up Auto Farm & manual Hold-LMB).",
        Callback = function(v) S.farm.fastM1 = v end,
    })
    bossBox:AddToggle("FBAutoCrit", {
        Text = "Auto Critical (R)",
        Default = false,
        Callback = function(v) S.farm.autoCritical = v end,
    })
    bossBox:AddToggle("FBAutoSkills", {
        Text = "Auto Skills",
        Default = false,
        Callback = function(v) S.farm.autoSkills = v end,
    })
    bossBox:AddToggle("FBAutoEquip", {
        Text = "Auto Equip Weapon",
        Default = false,
        Callback = function(v) S.farm.autoEquipWeapon = v end,
    })
    bossBox:AddToggle("FBAutoExecute", {
        Text = "Auto Execute",
        Default = false,
        Callback = function(v) S.farm.autoExecute = v end,
    })
    bossBox:AddDivider("InstaKill (Network Ownership)")
    S._factionUI.instaKillStatus = bossBox:AddLabel("InstaKill: Off | Owned: 0/0 | Kills: 0", true)
    bossBox:AddToggle("FBInstaKill", {
        Text = "InstaKill (Owned Mobs)",
        Default = false,
        Tooltip = "Instantly kills mobs whose Network Ownership is on your client once their HP% drops to or below the threshold. Skips server-owned mobs to avoid client desync.",
        Callback = function(v) S.farm.instaKill = v end,
    })
    bossBox:AddToggle("FBViewNetOwner", {
        Text = "View Network Ownership",
        Default = false,
        Tooltip = "Highlights nearby mobs by Network Ownership: GREEN = Owned by you (InstaKill works), RED = Server/Other owned.",
        Callback = function(v)
            S.farm.viewNetOwner = v
            if not v and S._instaKill and S._instaKill.clearHighlights then
                S._instaKill.clearHighlights()
            end
        end,
    })
    bossBox:AddSlider("FBInstaKillThreshold", {
        Text = "InstaKill HP Threshold",
        Default = 80,
        Min = 10,
        Max = 100,
        Rounding = 0,
        Compact = true,
        Suffix = "%",
        Callback = function(v) S.farm.instaKillThreshold = v end,
    })
    bossBox:AddDropdown("FBInstaKillMethod", {
        Text = "InstaKill Method",
        Values = { "Health (0)", "Void (-5000)", "Hybrid (Health + Void)" },
        Default = "Health (0)",
        Callback = function(v) S.farm.instaKillMethod = v end,
    })
    bossBox:AddSlider("FBInstaKillRange", {
        Text = "InstaKill Scan Range",
        Default = 150,
        Min = 30,
        Max = 400,
        Rounding = 0,
        Compact = true,
        Suffix = " studs",
        Callback = function(v) S.farm.instaKillRange = v end,
    })
    bossBox:AddButton({ Text = "Stop All Automation", Risky = true, Func = stopAllAutomations })

    local islandBossBox = mobTab:AddGroupbox({ Side = "Right", Name = "Auto Island Boss", IconName = "skull" })
    local lblIslandBoss = islandBossBox:AddLabel("Island Boss: Idle | Kills: 0 | Chests: 0", true)
    islandBossBox:AddToggle("FBAutoIslandBoss", {
        Text = "Auto Island Boss",
        Default = false,
        Tooltip = "Automatically hops across islands to find bosses, fights them from below (facing up), and loots their Boss War Chest.",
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
    islandBossBox:AddDropdown("FBIslandBossTarget", {
        Text = "Boss Route",
        Values = (S._islandBoss and S._islandBoss.getTargetValues and S._islandBoss.getTargetValues()) or { "All Island Bosses" },
        Default = "All Island Bosses",
        Callback = function(v) S.islandBoss.target = v end,
    })
    islandBossBox:AddSlider("FBIslandBossDepth", {
        Text = "Under-Boss Depth",
        Default = 8.5,
        Min = 5.0,
        Max = 15.0,
        Rounding = 1,
        Compact = true,
        Suffix = " studs",
        Callback = function(v) S.islandBoss.underDepth = v end,
    })
    islandBossBox:AddToggle("FBIslandBossSkills", {
        Text = "Use Skills On Boss",
        Default = true,
        Callback = function(v) S.islandBoss.useSkills = v end,
    })
    islandBossBox:AddToggle("FBIslandBossSigil", {
        Text = "Auto Activate Boss Sigils",
        Default = true,
        Tooltip = "Automatically activates boss summon Sigils (e.g. Axe-Hand Morgan Sigil) if the boss is not spawned yet.",
        Callback = function(v) S.islandBoss.autoActivateSigil = v end,
    })
    islandBossBox:AddToggle("FBIslandBossLoot", {
        Text = "Auto Loot Boss Chest",
        Default = true,
        Callback = function(v) S.islandBoss.lootChest = v end,
    })
    islandBossBox:AddSlider("FBIslandBossPostWait", {
        Text = "Post-Kill Chest Wait",
        Default = 5,
        Min = 1,
        Max = 15,
        Rounding = 0,
        Compact = true,
        Suffix = "s",
        Callback = function(v) S.islandBoss.postKillWait = v end,
    })
    islandBossBox:AddToggle("FBIslandBossHop", {
        Text = "Server Hop When All Dead",
        Default = false,
        Callback = function(v) S.islandBoss.serverHopIfAllDead = v end,
    })

    -- ========================================================================
    -- 2. QUESTS & OUTPOST
    -- ========================================================================
    local storyBox = questTab:AddGroupbox({ Side = "Left", Name = "Story & Missions", IconName = "compass" })
    local lblStoryLive = storyBox:AddLabel("Quest: - | Task: - | Done: 0", true)
    storyBox:AddToggle("FBAutoStory", {
        Text = "Auto Main Story",
        Default = false,
        Tooltip = "Seamless all-arc story runner: smart dialogue, 7 minigames, cutscene skip, safe sky glide, under-farm combat & 4-stage anti-stuck.",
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
    storyBox:AddToggle("FBStoryDialogue", {
        Text = "Auto Skip Dialogue (Standalone)",
        Default = false,
        Callback = function(v) S.story.autoDialogue = v end,
    })
    storyBox:AddToggle("FBStoryMinigames", {
        Text = "Auto Complete Minigames",
        Default = true,
        Tooltip = "Auto-completes RockSmash, Balance, CircleClick, Pickpocket, Lockpick, RiceballShaping & React.",
        Callback = function(v) S.story.autoMinigames = v end,
    })
    storyBox:AddToggle("FBStoryCutscene", {
        Text = "Auto Skip Cutscenes",
        Default = true,
        Callback = function(v) S.story.autoSkipCutscene = v end,
    })
    storyBox:AddToggle("FBStoryUnderFarm", {
        Text = "Under-Farm Story Mobs",
        Default = true,
        Tooltip = "Fights story bosses & duel mobs from safely underneath facing straight up + Sky Heal.",
        Callback = function(v) S.story.useUnderFarm = v end,
    })
    storyBox:AddToggle("FBStoryAntiStuck", {
        Text = "Anti-Stuck Auto-Skip",
        Default = true,
        Tooltip = "Automatically resyncs, fast-travels, or temporarily rotates past level/PvP-gated quests after 28s.",
        Callback = function(v) S.story.antiStuckSkip = v end,
    })
    storyBox:AddButton({
        Text = "Reset Skipped Quests",
        Func = function()
            if S._story and S._story.clearSkips then S._story.clearSkips() end
            library:Notify("Story skip cooldowns cleared", 2)
        end,
    })
    storyBox:AddDivider("Missions")
    storyBox:AddToggle("FBAutoMission", {
        Text = "Auto Farm Mission",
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
    storyBox:AddDropdown("FBMissionMode", {
        Text = "Mission Mode",
        Values = { "PvE", "PvP" },
        Default = "PvE",
        Callback = function(v) S.mission.mode = v end,
    })

    local outpostBox = questTab:AddGroupbox({ Side = "Right", Name = "Outpost Capture", IconName = "flag" })
    local lblQuestLive = outpostBox:AddLabel("Story: Idle | Outpost: Idle", true)
    outpostBox:AddToggle("FBAutoOutpost", {
        Text = "Auto Capture Outpost",
        Default = false,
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
    outpostBox:AddDropdown("FBOutpostTarget", {
        Text = "Outpost Target",
        Values = getOutpostDropdownList(),
        Default = "Auto (Best Purse)",
        Callback = function(v) S.outpost.target = v end,
    })
    outpostBox:AddSlider("FBOutpostDepth", {
        Text = "Outpost Hang Depth",
        Default = 9,
        Min = 4,
        Max = 22,
        Rounding = 1,
        Compact = true,
        Suffix = " studs",
        Callback = function(v) S.outpost.hangDepth = v end,
    })

    -- ========================================================================
    -- 2B. AUTO SHIP FARM (HUNT ORDERS)
    -- ========================================================================
    local shipLeft = shipTab:AddGroupbox({ Side = "Left", Name = "Auto Ship Farm", IconName = "ship" })
    local lblShipLive = shipLeft:AddLabel("Ship: Idle | Cycles: 0 | Chests: 0", true)
    S._factionUI.shipFaction = shipLeft:AddLabel("Mode: - | Orders: -", true)
    shipLeft:AddToggle("FBAutoShipFarm", {
        Text = "Auto Ship Farm",
        Default = false,
        Tooltip = "Recall/Spawn ship -> Take Hunt Order -> Sail -> Board enemy ship -> Farm crew from below -> Loot chests -> Wait & repeat.",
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
        Text = "Ship to Spawn",
        Values = (S._ship and S._ship.getBoatValues and S._ship.getBoatValues()) or { "Auto (Best Owned)" },
        Default = "Auto (Best Owned)",
        Callback = function(v) S.ship.boatId = v end,
    })
    shipLeft:AddButton("Refresh Owned Ships", function()
        pcall(function()
            if S._ship and S._ship.getBoatValues then
                shipBoatDrop:SetValues(S._ship.getBoatValues())
            end
        end)
        library:Notify("Ship list refreshed", 1.8)
    end)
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

    local shipRight = shipTab:AddGroupbox({ Side = "Right", Name = "Combat, Loot & Dock", IconName = "anchor" })
    shipRight:AddSlider("FBShipUnderDepth", {
        Text = "Under-Deck Depth",
        Default = 8.2,
        Min = 5.0,
        Max = 14.0,
        Rounding = 1,
        Compact = true,
        Suffix = " studs",
        Callback = function(v) S.ship.underDepth = v end,
    })
    shipRight:AddSlider("FBShipLoopDelay", {
        Text = "Loop Cooldown Delay",
        Default = 10,
        Min = 1,
        Max = 60,
        Rounding = 0,
        Compact = true,
        Suffix = "s",
        Callback = function(v) S.ship.loopDelay = v end,
    })
    shipRight:AddToggle("FBShipBoost", {
        Text = "Boost While Sailing",
        Default = true,
        Callback = function(v) S.ship.useBoost = v end,
    })
    shipRight:AddToggle("FBShipSkills", {
        Text = "Use Skills On Deck Crew",
        Default = true,
        Callback = function(v) S.ship.useSkills = v end,
    })
    shipRight:AddToggle("FBShipAutoEquip", {
        Text = "Auto Equip Weapon",
        Default = true,
        Callback = function(v) S.ship.autoEquipWeapon = v end,
    })
    shipRight:AddToggle("FBShipSeaChest", {
        Text = "Loot Sea Hunt Chest Too",
        Default = true,
        Tooltip = "Also loot the HuntOrder sea chest that spawns after choosing Spoils/sinking the enemy ship.",
        Callback = function(v) S.ship.lootSeaChest = v end,
    })
    shipRight:AddDivider("Quick Actions")
    shipRight:AddButton("TP -> Harbour Board & Dock", function()
        task.spawn(function()
            if S._ship and S._ship.glideToDock then
                S._ship.glideToDock(function() return S.live and not S.unloading end)
            end
            library:Notify("Landed on Loguetown Harbour Dock", 2)
        end)
    end)
    shipRight:AddButton("Recall & Spawn Ship Now", function()
        task.spawn(function()
            local b = (S._ship and S._ship.recallAndSpawn) and S._ship.recallAndSpawn(function() return S.live and not S.unloading end) or nil
            if not S.ship.enabled and not S.outpost.enabled and not S.world.autoHopLoot then
                releaseUnderHoldSafely(CFrame.new(6546, 17, 1092))
            end
            if b then
                library:Notify("Ship ready: " .. tostring(b.Name), 2)
            else
                library:Notify("Ship spawn failed (check dock/cooldown)", 2.5)
            end
        end)
    end)

    -- ========================================================================
    -- 3. FISHING
    -- ========================================================================
    local fishLeft = fishTab:AddGroupbox({ Side = "Left", Name = "Auto Fish", IconName = "anchor" })
    local lblFishLive = fishLeft:AddLabel("Fish: Idle | Caught: 0", true)
    fishLeft:AddToggle("FBAutoFish", {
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
    fishLeft:AddDropdown("FBFishBait", {
        Text = "Fish Bait",
        Values = { "Any (Auto)", "Worm Bait", "Minnow Lure", "Bloodworms", "Shrimp Bits", "Cut Squid" },
        Default = "Any (Auto)",
        Callback = function(v)
            S.fish.baitType = v
            fishLastBaitSynced = nil
        end,
    })
    fishLeft:AddDropdown("FBFishMinTier", {
        Text = "Min Fish Tier",
        Values = { "All (Common+)", "Rare+", "Epic+", "Legendary+", "Mythic Only" },
        Default = "All (Common+)",
        Callback = function(v)
            S.fish.minTier = FISH_TIER_MAP[v] or 1
        end,
    })
    fishLeft:AddToggle("FBFishAutoBuy", {
        Text = "Auto Buy Bait (Fisherman)",
        Default = true,
        Callback = function(v) S.fish.autoBuyBait = v end,
    })

    local fishRight = fishTab:AddGroupbox({ Side = "Right", Name = "Tuning & Spot", IconName = "sliders-horizontal" })
    fishRight:AddSlider("FBFishDelay", {
        Text = "Reel Catch Delay",
        Default = 3.15,
        Min = 3.05,
        Max = 5.0,
        Rounding = 2,
        Compact = true,
        Suffix = "s",
        Callback = function(v) S.fish.catchDelay = math.max(3.05, tonumber(v) or 3.15) end,
    })
    fishRight:AddToggle("FBFishPerfect", {
        Text = "Perfect Catch Bonus",
        Default = true,
        Callback = function(v) S.fish.perfectCatch = v end,
    })
    fishRight:AddDivider("Dock Teleport")
    fishRight:AddButton("TP -> Goa Fisherman", function()
        tpToCFrame(CFrame.new(GOA_FISHERMAN_POS), true)
        library:Notify("TP -> Goa Fisherman Dock", 2)
    end)

    -- ========================================================================
    -- 4. PARRY & DEFENSE
    -- ========================================================================
    local parryLeft = parryTab:AddGroupbox({ Side = "Left", Name = "Auto Parry & Defense", IconName = "shield" })
    S._factionUI.parryStatus = parryLeft:AddLabel("Parry: Idle | P:0 (Perf:0) D:0 | DB:0 Proj:0", true)
    parryLeft:AddToggle("FBAutoParry", {
        Text = "Auto Parry",
        Default = false,
        Tooltip = "All-in-one Auto Parry (AnimID timing, projectiles, hitboxes, velocity prediction, ping compensation & smart evade active automatically).",
        Callback = function(v) S.parry.autoParry = v end,
    })
    parryLeft:AddToggle("FBDodgeUnparry", {
        Text = "Auto Dodge Unparryables",
        Default = true,
        Tooltip = "Spot Dodge / directional Smart Evade against unparryable, grab & massive AoE attacks.",
        Callback = function(v) S.parry.autoDodgeUnparryable = v end,
    })
    parryLeft:AddToggle("FBParryOrange", {
        Text = "Parry Guardbreaks (Orange)",
        Default = true,
        Tooltip = "ON = parry orange guardbreaks (auto-dodges when posture >= 72%); OFF = always dodge.",
        Callback = function(v) S.parry.parryOrange = v end,
    })
    parryLeft:AddToggle("FBParryFace", {
        Text = "Auto Face Attacker",
        Default = true,
        Callback = function(v) S.parry.autoFace = v end,
    })
    parryLeft:AddToggle("FBAutoQTE", {
        Text = "Auto QTE",
        Default = false,
        Callback = function(v) S.parry.autoQTE = v end,
    })

    local parryRight = parryTab:AddGroupbox({ Side = "Right", Name = "Timing & Visuals", IconName = "gauge" })
    parryRight:AddSlider("FBParryRange", {
        Text = "Parry Range",
        Default = 28,
        Min = 10,
        Max = 60,
        Rounding = 0,
        Compact = true,
        Suffix = " studs",
        Callback = function(v) S.parry.range = v end,
    })
    parryRight:AddSlider("FBParryLead", {
        Text = "Parry Lead Time",
        Default = 65,
        Min = 10,
        Max = 180,
        Rounding = 0,
        Compact = true,
        Suffix = " ms",
        Callback = function(v) S.parry.leadMs = v end,
    })
    parryRight:AddSlider("FBParryHold", {
        Text = "Block Hold",
        Default = 130,
        Min = 80,
        Max = 300,
        Rounding = 0,
        Compact = true,
        Suffix = " ms",
        Callback = function(v) S.parry.holdMs = v end,
    })
    parryRight:AddDivider("Visuals & Telemetry")
    parryRight:AddToggle("FBViewAttackHitbox", {
        Text = "View Attack Hitbox (3D)",
        Default = false,
        Tooltip = "Shows live 3D attack telegraphs, melee/boss ranges, projectile trajectories & dodge arrows.",
        Callback = function(v)
            S.parry.viewHitbox = v
            if not v and S._parryEngine and S._parryEngine.clearHitboxViz then
                S._parryEngine.clearHitboxViz()
            end
        end,
    })
    parryRight:AddToggle("FBParryLogHud", {
        Text = "Floating Parry Log HUD",
        Default = false,
        Tooltip = "Draggable real-time combat timing log overlay (PARRY / BLOCK / HIT / DODGE + delta ms).",
        Callback = function(v)
            S.parry.logHud = v
            if S._parryEngine and S._parryEngine.setParryHudVisible then
                S._parryEngine.setParryHudVisible(v)
            end
        end,
    })
    S._factionUI.parryLogSummary = parryRight:AddLabel("Perf:0 (0%) | Blk:0 | Hit:0 | Ev:0 | AvgΔ:+0ms | Logs:0", true)
    S._factionUI.parryLogText = parryRight:AddLabel("No combat events logged yet.", true)
    parryRight:AddButton("Copy Log JSON", function()
        if S._parryEngine and S._parryEngine.exportLogsJSON then
            local json = S._parryEngine.exportLogsJSON()
            if type(setclipboard) == "function" then
                pcall(setclipboard, json)
                library:Notify("Copied " .. tostring(#S._parryEngine.logs) .. " parry log entries", 2.5)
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
            library:Notify("Parry log cleared", 1.8)
        end
    end):AddButton("Reset Calibrations", function()
        if S._parryEngine and S._parryEngine.resetCalibrations then
            S._parryEngine.resetCalibrations()
            library:Notify("Parry calibrations reset", 2)
        end
    end)

    -- ========================================================================
    -- 4B. LOCK-ON & TARGET AIM
    -- ========================================================================
    local lockLeft = lockTab:AddGroupbox({ Side = "Left", Name = "Target Lock-On", IconName = "crosshair" })
    S._factionUI.lockOnStatus = lockLeft:AddLabel("Lock-On: Unlocked", true)
    lockLeft:AddToggle("FBLockOn", {
        Text = "Enable Lock-On",
        Default = false,
        Tooltip = "Locks camera, character facing, and skill/projectile aim onto the selected target.",
        Callback = function(v)
            if S._lockOn and S._lockOn.setEnabled then
                S._lockOn.setEnabled(v)
            else
                S.lockOn.enabled = v
            end
        end,
    }):AddKeyPicker("FBLockOnKey", {
        Default = "T",
        Mode = "Toggle",
        SyncToggleState = true,
        Text = "Lock-On",
    })
    lockLeft:AddButton("Switch Next Target", function()
        if S._lockOn and S._lockOn.cycle then
            S._lockOn.cycle(1)
        end
    end):AddKeyPicker("FBLockCycleKey", {
        Default = "Y",
        Mode = "Press",
        Text = "Switch Target",
        Callback = function()
            if S._lockOn and S._lockOn.cycle then
                S._lockOn.cycle(1)
            end
        end,
    })
    lockLeft:AddButton("Unlock / Clear Target", function()
        if S.library and S.library.Toggles and S.library.Toggles.FBLockOn then
            S.library.Toggles.FBLockOn:SetValue(false)
        elseif S._lockOn and S._lockOn.setEnabled then
            S._lockOn.setEnabled(false)
        end
    end)

    lockLeft:AddDivider("Lock Modes")
    lockLeft:AddToggle("FBLockCamera", {
        Text = "Camera Lock",
        Default = true,
        Callback = function(v) S.lockOn.cameraLock = v end,
    })
    lockLeft:AddToggle("FBLockFace", {
        Text = "Character Face Target",
        Default = true,
        Callback = function(v) S.lockOn.faceTarget = v end,
    })
    lockLeft:AddToggle("FBLockSkillAim", {
        Text = "Skill & Projectile Aim Redirect",
        Default = true,
        Tooltip = "Redirects Mouse.GetTargetFromMouse, Mouse.GetMousePosition, TargetLock, Soru & projectiles to the locked target.",
        Callback = function(v) S.lockOn.skillAim = v end,
    })
    lockLeft:AddToggle("FBLockSilentPitch", {
        Text = "3D Aerial Aim (RequestCFrame)",
        Default = true,
        Tooltip = "Adjusts server RequestCFrame LookVector pitch toward mid-air / Geppo locked targets.",
        Callback = function(v) S.lockOn.silentPitch = v end,
    })

    lockLeft:AddDivider("Target Filtering")
    lockLeft:AddDropdown("FBLockTargetMode", {
        Text = "Target Type",
        Values = { "Players & Mobs", "Players Only", "Mobs Only", "Bosses Only" },
        Default = "Players & Mobs",
        Callback = function(v)
            S.lockOn.targetMode = v
            if S._lockOn and S._lockOn.revalidate then S._lockOn.revalidate() end
        end,
    })
    lockLeft:AddDropdown("FBLockPriority", {
        Text = "Target Priority",
        Values = { "Cursor / Crosshair", "Nearest Distance", "Lowest HP" },
        Default = "Cursor / Crosshair",
        Callback = function(v) S.lockOn.priority = v end,
    })
    lockLeft:AddDropdown("FBLockAimPart", {
        Text = "Aim Part",
        Values = { "HumanoidRootPart", "Head", "Torso" },
        Default = "HumanoidRootPart",
        Callback = function(v) S.lockOn.aimPart = v end,
    })
    lockLeft:AddDropdown("FBLockOnLost", {
        Text = "On Target Lost / Dead",
        Values = { "Switch Next", "Unlock", "Wait Reacquire" },
        Default = "Switch Next",
        Callback = function(v) S.lockOn.onTargetLost = v end,
    })
    lockLeft:AddToggle("FBLockIgnoreFriends", {
        Text = "Ignore Roblox Friends",
        Default = true,
        Callback = function(v)
            S.lockOn.ignoreFriends = v
            if S._lockOn and S._lockOn.revalidate then S._lockOn.revalidate() end
        end,
    })
    lockLeft:AddToggle("FBLockSkipFaction", {
        Text = "Skip Same Faction",
        Default = false,
        Callback = function(v)
            S.lockOn.skipSameFaction = v
            if S._lockOn and S._lockOn.revalidate then S._lockOn.revalidate() end
        end,
    })
    lockLeft:AddToggle("FBLockSkipDowned", {
        Text = "Skip Downed / Knocked",
        Default = false,
        Callback = function(v)
            S.lockOn.skipDowned = v
            if S._lockOn and S._lockOn.revalidate then S._lockOn.revalidate() end
        end,
    })
    lockLeft:AddToggle("FBLockWallCheck", {
        Text = "Wall Check On Lock",
        Default = false,
        Callback = function(v) S.lockOn.wallCheck = v end,
    })

    local lockRight = lockTab:AddGroupbox({ Side = "Right", Name = "Tuning, Prediction & Visuals", IconName = "sliders-horizontal" })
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
    lockRight:AddToggle("FBLockUseFov", {
        Text = "Require Inside FOV",
        Default = true,
        Callback = function(v)
            S.lockOn.useFov = v
            if S._lockOn and S._lockOn.updateVisuals then S._lockOn.updateVisuals() end
        end,
    })
    lockRight:AddSlider("FBLockFov", {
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
        Text = "Camera Aim Y Offset",
        Default = 0.4,
        Min = -3.0,
        Max = 3.0,
        Rounding = 1,
        Compact = true,
        Suffix = " studs",
        Callback = function(v) S.lockOn.camHeightOffset = v end,
    })

    lockRight:AddDivider("Velocity Prediction")
    lockRight:AddToggle("FBLockPrediction", {
        Text = "Movement Prediction",
        Default = true,
        Callback = function(v) S.lockOn.prediction = v end,
    })
    lockRight:AddToggle("FBLockAutoPing", {
        Text = "Auto Ping Compensation",
        Default = true,
        Callback = function(v) S.lockOn.autoPingPred = v end,
    })
    lockRight:AddSlider("FBLockPredSec", {
        Text = "Base Prediction",
        Default = 0.11,
        Min = 0.00,
        Max = 0.35,
        Rounding = 2,
        Compact = true,
        Suffix = " s",
        Callback = function(v) S.lockOn.predictionSec = v end,
    })

    lockRight:AddDivider("Visual Indicators")
    lockRight:AddToggle("FBLockHighlight", {
        Text = "Target Highlight (Chams)",
        Default = true,
        Callback = function(v)
            S.lockOn.showHighlight = v
            if S._lockOn and S._lockOn.updateVisuals then S._lockOn.updateVisuals() end
        end,
    })
    lockRight:AddToggle("FBLockBillboard", {
        Text = "Target Info Reticle",
        Default = true,
        Callback = function(v)
            S.lockOn.showBillboard = v
            if S._lockOn and S._lockOn.updateVisuals then S._lockOn.updateVisuals() end
        end,
    })
    lockRight:AddToggle("FBLockTracer", {
        Text = "Target Tracer Line",
        Default = true,
        Callback = function(v)
            S.lockOn.showTracer = v
            if S._lockOn and S._lockOn.updateVisuals then S._lockOn.updateVisuals() end
        end,
    })
    lockRight:AddToggle("FBLockFovCircle", {
        Text = "Show FOV Circle",
        Default = false,
        Callback = function(v)
            S.lockOn.showFovCircle = v
            if S._lockOn and S._lockOn.updateVisuals then S._lockOn.updateVisuals() end
        end,
    })

    -- ========================================================================
    -- 5. HAKI & STATS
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
    hakiLeft:AddToggle("FBAutoConq", {
        Text = "Auto Conqueror (Standstill)",
        Default = false,
        Callback = function(v) S.haki.autoConqueror = v end,
    })
    hakiLeft:AddDivider("Auto Conqueror Mob Farm")
    S._factionUI.conqFarmStatus = hakiLeft:AddLabel("Conq Farm: Idle", true)
    hakiLeft:AddToggle("FBAutoConqFarm", {
        Text = "Auto Conq Farm (Gather & Attach)",
        Default = false,
        Tooltip = "Gathers at least Min Mobs together, attaches safely underneath, charges Conqueror for Conq Charge Time (1.5s), and releases.",
        Callback = function(v)
            S.haki.autoConqFarm = v
            if not v and S._conqFarm and S._conqFarm.stop then
                pcall(S._conqFarm.stop)
            end
        end,
    })
    hakiLeft:AddSlider("FBConqMinMobs", {
        Text = "Min Mobs to Gather",
        Default = 4,
        Min = 1,
        Max = 8,
        Rounding = 0,
        Compact = true,
        Callback = function(v) S.haki.conqMinMobs = v end,
    })
    hakiLeft:AddSlider("FBConqChargeSec", {
        Text = "Conq Charge Time",
        Default = 1.5,
        Min = 0.4,
        Max = 3.5,
        Rounding = 1,
        Compact = true,
        Suffix = " s",
        Callback = function(v) S.haki.conqChargeSec = v end,
    })
    hakiLeft:AddSlider("FBConqHoverHeight", {
        Text = "Hover Height Above Mobs",
        Default = 8,
        Min = 5,
        Max = 14,
        Rounding = 0,
        Compact = true,
        Suffix = " studs",
        Callback = function(v) S.haki.conqHoverHeight = v end,
    })
    hakiLeft:AddDivider("Buso & Observation")
    hakiLeft:AddToggle("FBAutoEmission", {
        Text = "Auto Emission (Heavy / M1)",
        Default = false,
        Callback = function(v) S.haki.autoEmission = v end,
    })
    hakiLeft:AddToggle("FBAutoObsTrial", {
        Text = "Auto Observation Orb (G / F)",
        Default = false,
        Callback = function(v) S.haki.autoObsTrial = v end,
    })
    hakiLeft:AddSlider("FBObsLeadMs", {
        Text = "Obs Timing Lead",
        Default = 130,
        Min = 20,
        Max = 300,
        Rounding = 0,
        Compact = true,
        Suffix = " ms",
        Callback = function(v) S.haki.obsLeadMs = v end,
    })

    local statRight = hakiTab:AddGroupbox({ Side = "Right", Name = "Stats & Progress", IconName = "bar-chart-2" })
    statRight:AddToggle("FBAutoStats", {
        Text = "Auto Assign Stats",
        Default = false,
        Callback = function(v) S.haki.autoStats = v end,
    })
    statRight:AddDropdown("FBStatTarget", {
        Text = "Stat Target",
        Values = { "Strength", "Vitality", "Will" },
        Default = "Strength",
        Callback = function(v) S.haki.statTarget = v end,
    })
    statRight:AddDivider("Live Haki")
    local lblHakiTab = statRight:AddLabel("Buso: - | Ken: - | Conq: -", true)
    S._factionUI.hakiGateTab = statRight:AddLabel("Haki Gate: -", true)
    statRight:AddToggle("FBHakiTrialHud", {
        Text = "Haki Trial & CD HUD",
        Default = false,
        Tooltip = "Floating mini UI showing Adv Buso/Obs progress, trial cooldowns, and active trial keys.",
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
    -- 6. LOOT & FRUIT DEALER
    -- ========================================================================
    local lootLeft = lootTab:AddGroupbox({ Side = "Left", Name = "Chest & Fruit Farm", IconName = "gem" })
    local lblLootLive = lootLeft:AddLabel("Loot: Idle", true)
    lootLeft:AddToggle("FBAutoHopLoot", {
        Text = "Auto Chest & Fruit",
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
    lootLeft:AddToggle("FBInstaLoot", {
        Text = "Insta-Loot Opened Chests",
        Default = false,
        Tooltip = "Automatically claim all items and close modal when you manually open a chest.",
        Callback = function(v) S.world.instaLootOpened = v end,
    })
    lootLeft:AddDropdown("FBLootMode", {
        Text = "Loot Target",
        Values = { "Chests + Fruits", "Chests Only", "Fruits Only" },
        Default = "Chests + Fruits",
        Callback = function(v)
            S.world.includeChests = (v == "Chests + Fruits" or v == "Chests Only")
            S.world.includeFruits = (v == "Chests + Fruits" or v == "Fruits Only")
            S.world.includeFinds = false
        end,
    })
    lootLeft:AddDropdown("FBChestRarity", {
        Text = "Min Chest Rarity",
        Values = { "All", "Rare+", "Epic+", "Mythic+", "Legendary Only" },
        Default = "All",
        Callback = function(v) S.world.chestMinRarity = v end,
    })
    lootLeft:AddSlider("FBUnderDepth", {
        Text = "Underground Depth",
        Default = 3.2,
        Min = 2.2,
        Max = 4.2,
        Rounding = 1,
        Compact = true,
        Suffix = " studs",
        Callback = function(v) S.world.underDepth = v end,
    })
    lootLeft:AddToggle("FBEmptyHop", {
        Text = "Server Hop If Empty",
        Default = false,
        Callback = function(v) S.world.autoHopServerEmpty = v end,
    })
    lootLeft:AddButton("Sweep Islands Once", function()
        task.spawn(API.RunFullIslandSweep)
    end)

    local dealerRight = lootTab:AddGroupbox({ Side = "Right", Name = "Fruit Dealer", IconName = "apple" })
    local lblDealer = dealerRight:AddLabel("Stock: Scanning...", true)
    dealerRight:AddToggle("FBDealerAlert", {
        Text = "Fruit Dealer Stock Alert",
        Default = false,
        Callback = function(v) S.world.dealerAlert = v end,
    })
    dealerRight:AddToggle("FBDealerBuy", {
        Text = "Auto Buy Dealer Fruit",
        Default = false,
        Callback = function(v) S.world.dealerAutoBuy = v end,
    })
    dealerRight:AddDropdown("FBDealerFruit", {
        Text = "Target Fruit",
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
    dealerRight:AddButton("TP -> Fruit Dealer (Shoreline Scan)", function()
        task.spawn(findAndTPToFruitDealer)
    end)
    dealerRight:AddButton("Preview Fruit Dealer Stock UI", function()
        pcall(function()
            local sm = require(LocalPlayer.PlayerGui.MainGui.Store)
            if sm and type(sm.Open) == "function" then sm.Open("FruitDealer") end
        end)
    end)

    local notifRight = lootTab:AddGroupbox({ Side = "Right", Name = "Devil Fruit Notifier", IconName = "bell-ring" })
    local lblFruitNotif = notifRight:AddLabel("Notifier: Watching...", true)
    notifRight:AddToggle("FBFruitNotifier", {
        Text = "Devil Fruit Notifier",
        Default = true,
        Tooltip = "Alerts with sound, floating banner, island name & distance the moment a Devil Fruit spawns (WorldFruits + FindEvent + Server).",
        Callback = function(v)
            S.fruitNotifier.enabled = v
            if not v and S._fruitNotifier and S._fruitNotifier.destroy then
                S._fruitNotifier.destroy()
            end
        end,
    })
    notifRight:AddToggle("FBFruitSound", {
        Text = "Sound Chime Alert",
        Default = true,
        Callback = function(v) S.fruitNotifier.soundAlert = v end,
    })
    notifRight:AddToggle("FBFruitBanner", {
        Text = "Floating Alert Banner (TP / Grab)",
        Default = true,
        Callback = function(v)
            S.fruitNotifier.hudBanner = v
            if not v and S._fruitNotifier and S._fruitNotifier.destroy then
                S._fruitNotifier.destroy()
            end
        end,
    })
    notifRight:AddToggle("FBFruitAutoGrab", {
        Text = "Auto Collect Spawned Fruit",
        Default = false,
        Tooltip = "Automatically stealth-collects any detected Devil Fruit immediately.",
        Callback = function(v) S.fruitNotifier.autoCollect = v end,
    })
    notifRight:AddButton("TP -> Last Detected Fruit", function()
        if not (S._fruitNotifier and S._fruitNotifier.tpLast and S._fruitNotifier.tpLast()) then
            library:Notify("No Devil Fruit detected yet", 2)
        end
    end)
    notifRight:AddButton("Collect Last Detected Fruit", function()
        task.spawn(function()
            if not (S._fruitNotifier and S._fruitNotifier.grabLast and S._fruitNotifier.grabLast()) then
                library:Notify("No Devil Fruit detected yet", 2)
            end
        end)
    end)
    notifRight:AddButton("Preview Alert Banner & Sound", function()
        if S._fruitNotifier and S._fruitNotifier.testBanner then
            S._fruitNotifier.testBanner()
        end
    end)

    -- ========================================================================
    -- 7. TELEPORTS
    -- ========================================================================
    local tpLeft = tpTab:AddGroupbox({ Side = "Left", Name = "World Navigation", IconName = "map-pin" })
    local selectedFT = getFastTravelDests()[1]
    tpLeft:AddDropdown("FBFTDest", {
        Text = "Fast Travel",
        Values = getFastTravelDests(),
        Default = 1,
        Callback = function(v) selectedFT = v end,
    })
    tpLeft:AddButton("Fast Travel", function()
        local ft = Remotes:FindFirstChild("FastTravel")
        if ft and selectedFT then
            ft:FireServer(selectedFT)
            library:Notify("Fast Travel -> " .. tostring(selectedFT), 2.5)
        end
    end)

    local regions = getRegionList()
    local selectedRegion = regions[1] or "Goa Kingdom"
    tpLeft:AddDropdown("FBRegion", {
        Text = "Region",
        Values = regions,
        Default = 1,
        Searchable = true,
        Callback = function(v) selectedRegion = v end,
    })
    tpLeft:AddButton("TP Region", function()
        local pos = getRegionPosition(selectedRegion)
        if pos then
            moveToCFrame(CFrame.new(pos + Vector3.new(0, 14, 0)), true)
            library:Notify("TP -> " .. selectedRegion, 2)
        end
    end)

    local npcList = getQuestNPCList()
    local selectedNPC = npcList[1]
    tpLeft:AddDropdown("FBQuestNPC", {
        Text = "Quest NPC",
        Values = npcList,
        Default = 1,
        Searchable = true,
        Callback = function(v) selectedNPC = v end,
    })
    tpLeft:AddButton("TP NPC", function()
        local npc = findQuestNPC(selectedNPC)
        local pos = npc and getModelPosition(npc)
        if pos then
            moveToCFrame(CFrame.new(pos + Vector3.new(0, 3, 4)), true)
            library:Notify("TP -> " .. tostring(npc.Name), 2)
        else
            library:Notify("NPC streamed out (TP to Region first)", 2.5)
        end
    end)

    local tpRight = tpTab:AddGroupbox({ Side = "Right", Name = "Haki Masters & Shops", IconName = "sparkles" })
    tpRight:AddButton("Genryu (Base Buso)", function()
        local pos = resolveHakiTrainerPos("Armament Island", "Base Armament", Vector3.new(-4838, 422, 11294))
        tpToCFrame(CFrame.new(pos + Vector3.new(0, 3, 4)), true)
        library:Notify("TP -> Genryu (Base Armament)", 2)
    end):AddButton("Kurogane (Adv Buso)", function()
        local pos = resolveHakiTrainerPos("Armament Island", "Advanced Armament", Vector3.new(-4330, 562, 11721))
        tpToCFrame(CFrame.new(pos + Vector3.new(0, 3, 4)), true)
        library:Notify("TP -> Kurogane (Adv Armament)", 2)
    end)
    tpRight:AddButton("Mei (Base Ken)", function()
        local pos = resolveHakiTrainerPos("Observation Island", "Base Observation", Vector3.new(1186, 601, 8983))
        tpToCFrame(CFrame.new(pos + Vector3.new(0, 3, 4)), true)
        library:Notify("TP -> Mei (Base Observation)", 2)
    end):AddButton("Sayuri (Adv Ken)", function()
        local pos = resolveHakiTrainerPos("Observation Island", "Advanced Observation", Vector3.new(6184, 1181, 5818))
        tpToCFrame(CFrame.new(pos + Vector3.new(0, 3, 4)), true)
        library:Notify("TP -> Sayuri (Adv Observation)", 2)
    end)
    tpRight:AddButton("Daigo (Base Conq)", function()
        local pos = resolveHakiTrainerPos("Goa Kingdom", "Base Conqueror", Vector3.new(-1796, 323, 51))
        tpToCFrame(CFrame.new(pos + Vector3.new(0, 3, 4)), true)
        library:Notify("TP -> Daigo (Base Conqueror)", 2)
    end):AddButton("Adv Conqueror", function()
        local pos = resolveHakiTrainerPos("Goa Kingdom", "Advanced Conqueror", Vector3.new(-2358, 275, -902))
        tpToCFrame(CFrame.new(pos + Vector3.new(0, 3, 4)), true)
        library:Notify("TP -> Advanced Conqueror", 2)
    end)
    tpRight:AddDivider("Town Spots")
    tpRight:AddButton("Fruit Dealer (Auto Find)", function()
        task.spawn(findAndTPToFruitDealer)
    end):AddButton("Goa Fisherman", function()
        tpToCFrame(CFrame.new(GOA_FISHERMAN_POS), true)
        library:Notify("TP -> Goa Fisherman Dock", 2)
    end)
    tpRight:AddButton("Marine Outpost", function()
        tpToCFrame(CFrame.new(Vector3.new(-2634, 24, 4130)), true)
        library:Notify("TP -> Marine Outpost", 2)
    end):AddButton("Cutlass Yara (Goa)", function()
        tpToCFrame(CFrame.new(Vector3.new(-2122, 22, 18)), true)
        library:Notify("TP -> Cutlass Yara (Goa Kingdom)", 2)
    end)

    -- ========================================================================
    -- 8. ESP & CAMERA
    -- ========================================================================
    local espLeft = espTab:AddGroupbox({ Side = "Left", Name = "ESP Overlays", IconName = "scan-eye" })
    espLeft:AddToggle("FBESPPlayers", { Text = "Player ESP", Default = true, Callback = function(v) S.esp.players = v end })
    espLeft:AddToggle("FBESPPlayersFar", { Text = "Far / Unstreamed Players", Default = true, Tooltip = "Shows distant players outside StreamingEnabled range with island name & estimated distance.", Callback = function(v) S.esp.playersFar = v end })
    espLeft:AddToggle("FBESPChams", { Text = "Player Chams", Default = true, Callback = function(v) S.esp.playerChams = v end })
    espLeft:AddToggle("FBESPAdvPlr", { Text = "Player Style / Posture", Default = true, Callback = function(v) S.esp.advancedPlayers = v end })
    espLeft:AddToggle("FBESPMobs", { Text = "Mob & Boss ESP", Default = false, Callback = function(v) S.esp.mobs = v end })
    espLeft:AddToggle("FBESPChests", { Text = "Chest ESP (Rarity)", Default = false, Callback = function(v) S.esp.chests = v end })
    espLeft:AddToggle("FBESPChestItems", { Text = "Show Chest Items", Default = true, Callback = function(v) S.esp.chestItems = v end })
    espLeft:AddToggle("FBESPFruits", { Text = "Fruit ESP", Default = false, Callback = function(v) S.esp.fruits = v end })
    espLeft:AddToggle("FBESPNPCs", { Text = "NPC ESP", Default = false, Callback = function(v) S.esp.npcs = v end })
    espLeft:AddDivider("ESP Style")
    espLeft:AddToggle("FBESPBoxes", { Text = "2D Boxes (Outlined)", Default = true, Callback = function(v) S.esp.boxes = v end })
    espLeft:AddToggle("FBESPHealthBar", { Text = "Health Bars", Default = true, Callback = function(v) S.esp.healthBar = v end })
    espLeft:AddToggle("FBESPTracers", { Text = "Tracers", Default = false, Callback = function(v) S.esp.tracers = v end })
    espLeft:AddSlider("FBESPMaxDist", {
        Text = "Max ESP Distance",
        Default = 15000,
        Min = 500,
        Max = 15000,
        Rounding = 0,
        Compact = true,
        Suffix = "m",
        Callback = function(v) S.esp.maxDistance = v end,
    })

    local visRight = espTab:AddGroupbox({ Side = "Right", Name = "Camera & Lighting", IconName = "sun" })
    visRight:AddToggle("FBFullBright", {
        Text = "Full Bright",
        Default = false,
        Callback = function(v)
            S.esp.fullBright = v
            setFullBrightState(v)
        end,
    })
    visRight:AddToggle("FBCustomFov", {
        Text = "Custom FOV",
        Default = false,
        Callback = function(v) S.esp.customFov = v end,
    })
    visRight:AddSlider("FBFovVal", {
        Text = "Field of View",
        Default = 70,
        Min = 40,
        Max = 120,
        Rounding = 0,
        Compact = true,
        Callback = function(v) S.esp.fovValue = v end,
    })
    visRight:AddToggle("FBInfZoom", {
        Text = "Infinite Zoom",
        Default = false,
        Callback = function(v) S.movement.infZoom = v end,
    })
    visRight:AddToggle("FBNoShake", {
        Text = "No Screen Shake",
        Default = false,
        Callback = function(v) S.movement.noScreenShake = v end,
    })
    visRight:AddToggle("FBNameSpoof", {
        Text = "Hide Own HUD Name",
        Default = false,
        Callback = function(v) S.esp.nameSpoof = v end,
    })

    local radarBox = espTab:AddGroupbox({ Side = "Right", Name = "Player Radar UI", IconName = "radar" })
    radarBox:AddToggle("FBPlayerRadar", {
        Text = "Player Radar UI",
        Default = true,
        Callback = function(v)
            S.esp.playerRadar = v
            S._radar.update()
        end,
    })
    task.defer(function()
        if S.live and not S.unloading and S.esp.playerRadar and S._radar and S._radar.update then
            pcall(S._radar.update)
        end
    end)
    radarBox:AddToggle("FBRadarLiveOnly", {
        Text = "Only Live (Streamed) Players",
        Default = true,
        Callback = function(v)
            S.esp.radarLiveOnly = v
            S._radar.update()
        end,
    })
    radarBox:AddSlider("FBRadarRows", {
        Text = "Max Listed Players",
        Default = 5,
        Min = 3,
        Max = 10,
        Rounding = 0,
        Compact = true,
        Callback = function(v) S.esp.radarMaxRows = v end,
    })
    radarBox:AddSlider("FBRadarRange", {
        Text = "Radar Range (15000=All)",
        Default = 15000,
        Min = 100,
        Max = 15000,
        Rounding = 0,
        Compact = true,
        Suffix = "m",
        Callback = function(v) S.esp.radarMaxRange = v end,
    })
    radarBox:AddButton("Reset Radar Position", function()
        S._radar.resetPos()
        library:Notify("Radar position reset", 2)
    end)

    -- ========================================================================
    -- 9. MOVEMENT & QOL
    -- ========================================================================
    local moveLeft = moveTab:AddGroupbox({ Side = "Left", Name = "Movement", IconName = "wind" })
    moveLeft:AddToggle("FBWalkSpeedOn", { Text = "WalkSpeed", Default = false, Callback = function(v)
        S.movement.walkSpeedEnabled = v
        if not v then
            local c = getChar()
            local h = getHum(c)
            if c and h then h.WalkSpeed = tonumber(c:GetAttribute("BaseWalkSpeed")) or 16 end
        end
    end })
    moveLeft:AddSlider("FBWalkSpeed", { Text = "Walk Speed", Default = 32, Min = 16, Max = 150, Rounding = 0, Compact = true, Callback = function(v) S.movement.walkSpeed = v end })
    moveLeft:AddToggle("FBJumpOn", { Text = "JumpHeight", Default = false, Callback = function(v)
        S.movement.jumpHeightEnabled = v
        if not v then
            local c = getChar()
            local h = getHum(c)
            if c and h then h.JumpHeight = tonumber(c:GetAttribute("BaseJumpHeight")) or 7.2 end
        end
    end })
    moveLeft:AddSlider("FBJumpHeight", { Text = "Jump Height", Default = 14, Min = 7, Max = 60, Rounding = 0, Compact = true, Callback = function(v) S.movement.jumpHeight = v end })
    moveLeft:AddToggle("FBFly", { Text = "Fly", Default = false, Callback = function(v) S.movement.flyEnabled = v end }):AddKeyPicker("FBFlyKey", {
        Default = "None", Mode = "Toggle", SyncToggleState = true, Text = "Fly",
    })
    moveLeft:AddSlider("FBFlySpeed", { Text = "Fly Speed", Default = 200, Min = 20, Max = 250, Rounding = 0, Compact = true, Callback = function(v) S.movement.flySpeed = v end })
    moveLeft:AddToggle("FBNoclip", {
        Text = "Noclip",
        Default = false,
        Callback = function(v)
            S.movement.noclip = v
            if not v then restoreCollisions() end
        end,
    })
    moveLeft:AddToggle("FBInfGeppo", { Text = "Infinite Geppo", Default = false, Callback = function(v) S.movement.infGeppo = v end })
    moveLeft:AddToggle("FBNoDashCD", { Text = "No Dash Cooldown", Default = false, Callback = function(v) S.movement.noDashCooldown = v end })

    local survRight = moveTab:AddGroupbox({ Side = "Right", Name = "Survival & Travel", IconName = "heart-pulse" })
    survRight:AddToggle("FBNoFall", {
        Text = "No Fall Damage",
        Default = false,
        Callback = function(v)
            S.movement.noFallDamage = v
            if v then installNoFallHook() end
        end,
    })
    survRight:AddToggle("FBNoSlow", { Text = "No Slow / Water Penalty", Default = false, Callback = function(v) S.movement.noSlow = v end })
    survRight:AddToggle("FBOxygenGuard", { Text = "Oxygen Guard (No Drown)", Default = false, Callback = function(v) S.movement.oxygenGuard = v end })
    survRight:AddToggle("FBAntiBurn", {
        Text = "Anti Burn (Auto Roll Extinguish)",
        Default = false,
        Tooltip = "Detects Burn / Azure Burn / Asura Burn status on your character, auto-dashes to extinguish it, and clears burn VFX.",
        Callback = function(v) S.movement.antiBurn = v end,
    })
    survRight:AddToggle("FBInstantPrompts", {
        Text = "Instant Prompts",
        Default = false,
        Callback = function(v)
            S.movement.instantPrompts = v
            refreshAllPrompts()
        end,
    })
    survRight:AddToggle("FBAutoEat", { Text = "Auto Eat Food", Default = false, Callback = function(v) S.movement.autoEat = v end })
    survRight:AddToggle("FBTPDeath", { Text = "TP Back On Death", Default = false, Callback = function(v) S.movement.tpBackOnDeath = v end })
    survRight:AddToggle("FBClickTP", { Text = "Click TP (Ctrl + LMB)", Default = false, Callback = function(v) S.movement.clickTP = v end })
    survRight:AddSlider("FBTPThreshold", { Text = "TP Threshold (Close=Tween)", Default = 60, Min = 20, Max = 300, Rounding = 0, Compact = true, Suffix = " studs", Callback = function(v) S.movement.tpThreshold = v end })
    survRight:AddSlider("FBTweenSpeed", { Text = "Tween Speed", Default = 180, Min = 40, Max = 400, Rounding = 0, Compact = true, Suffix = " studs/s", Callback = function(v) S.movement.tweenSpeed = v end })

    -- ========================================================================
    -- 10. SAFETY & SERVER
    -- ========================================================================
    local safeLeft = safeTab:AddGroupbox({ Side = "Left", Name = "Protection", IconName = "shield-alert" })
    safeLeft:AddToggle("FBStaffDetect", { Text = "Staff Detection", Default = true, Callback = function(v) S.safety.staffDetect = v end })
    safeLeft:AddDropdown("FBStaffAction", {
        Text = "On Staff Join",
        Values = { "Notify Only", "Notify + Stop", "Notify + Hop" },
        Default = "Notify + Stop",
        Callback = function(v) S.safety.staffAction = v end,
    })
    safeLeft:AddToggle("FBPlayerGuard", { Text = "Auto Disable Near Players", Default = true, Callback = function(v) S.safety.playerGuard = v end })
    safeLeft:AddSlider("FBPlayerGuardDist", { Text = "Safe Disable Radius", Default = 300, Min = 50, Max = 1000, Rounding = 0, Compact = true, Suffix = " studs", Callback = function(v) S.safety.playerGuardDist = v end })
    safeLeft:AddToggle("FBNearbyRetreat", { Text = "Nearby Player Auto Retreat", Default = false, Callback = function(v) S.safety.nearbyRetreat = v end })
    safeLeft:AddSlider("FBNearbyRange", { Text = "Retreat Range", Default = 90, Min = 25, Max = 250, Rounding = 0, Compact = true, Suffix = " studs", Callback = function(v) S.safety.nearbyRange = v end })
    safeLeft:AddToggle("FBAntiAFK", { Text = "Anti-AFK", Default = true, Callback = function(v) S.safety.antiAFK = v end })

    local srvRight = safeTab:AddGroupbox({ Side = "Right", Name = "Server & Webhook", IconName = "server" })
    srvRight:AddButton("Server Hop", function()
        library:Notify("Finding open server...", 2)
        task.spawn(function()
            local ok, msg = hopToPublicServer()
            if not ok then library:Notify("Server Hop failed: " .. tostring(msg), 3) end
        end)
    end):AddButton({
        Text = "Rejoin",
        DoubleClick = true,
        Func = function()
            TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, LocalPlayer)
        end,
    })
    srvRight:AddDivider("Discord Webhook")
    srvRight:AddInput("FBWebhookUrl", {
        Text = "Webhook URL",
        Placeholder = "https://discord.com/api/webhooks/...",
        ClearTextOnFocus = false,
        Finished = true,
        Callback = function(v) S.safety.webhookUrl = v end,
    })
    srvRight:AddToggle("FBHookFruits", { Text = "Log World Fruits", Default = true, Callback = function(v) S.safety.webhookFruits = v end })
    srvRight:AddToggle("FBHookChests", { Text = "Log Mythic Chests", Default = true, Callback = function(v) S.safety.webhookChests = v end })
    srvRight:AddToggle("FBHookDealer", { Text = "Log Fruit Dealer", Default = true, Callback = function(v) S.safety.webhookDealer = v end })

    -- ========================================================================
    -- 11. SETTINGS (CONFIG + THEME + CODES + TELEMETRY)
    -- ========================================================================
    local sysBox = settingsTab:AddGroupbox({ Side = "Right", Name = "Theme, Codes & Info", IconName = "palette" })
    sysBox:AddDropdown("FBUITheme", {
        Text = "Theme",
        Values = UI_THEME_ORDER,
        Default = S.uiPrefs.theme,
        Callback = function(v) applyTheme(v) end,
    })
    local codeInput = ""
    sysBox:AddInput("FBCodeInput", {
        Text = "Redeem Code",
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
        library:Notify("Particles disabled", 2.5)
    end)
    sysBox:AddButton({ Text = "Unload Hub", Risky = true, DoubleClick = true, Func = API.Unload })

    sysBox:AddDivider("Live Account")
    local lblAcct = sysBox:AddLabel("Lv: - | Beli: - | SP: -", true)
    local lblHaki = sysBox:AddLabel("Buso: - | Ken: - | Conq: -", true)
    local lblStats = sysBox:AddLabel("Fish: 0 | Parries: 0 | Chests: 0", true)

    -- Auto-refresh mob & boss dropdowns silently
    spawnLoop("AutoListRefresh", function()
        task.wait(6)
        pcall(function()
            mobDrop:SetValues(getAvailableMobTypes())
            bossDrop:SetValues(getAvailableBosses())
        end)
    end)

    spawnLoop("LiveTelemetry", function()
        local sd = getServerData()
        local hp = sd.HakiUnlockProgression or {}
        local arm = hp.Armament or {}
        local obs = hp.Observation or {}
        local conq = hp.Conqueror or {}
        local armAdv = hp.Advancement and hp.Advancement.Armament or {}
        local obsAdv = hp.Advancement and hp.Advancement.Observation or {}
        local statusLine = getActiveStatusLine()
        local hakiText = string.format(
            "Buso: %s (Adv %d/3) | Ken: %s (Adv %d/3) | Conq: %s",
            arm.Unlocked and "On" or "Lock", tonumber(armAdv.Clears) or 0,
            obs.Unlocked and "On" or "Lock", tonumber(obsAdv.Clears) or 0,
            conq.Unlocked and "On" or "Lock"
        )
        local ft = S._faction.getTelemetry()
        local shipTargetHint = (ft.mode == "Marine") and "Pirate Raider / Bandit Junk (+Merit)" or "Marine Patrol (+Bounty)"
        local shipFacLine = (ft.orderTier > 0)
            and string.format("[%s] Target: %s | Open: T1-%d", ft.mode, shipTargetHint, ft.orderTier)
            or string.format("[%s] Orders Locked: %s", ft.mode, tostring(ft.orderLockReason))
        pcall(function()
            if S._factionUI.header then S._factionUI.header:SetText(ft.headerLine) end
            if S._factionUI.prog then S._factionUI.prog:SetText(ft.progressLine) end
            if S._factionUI.hakiGate then S._factionUI.hakiGate:SetText(ft.hakiGateLine) end
            if S._factionUI.commStatus then S._factionUI.commStatus:SetText(string.format("Commissions: %s | Claimed: %d", tostring(S.faction.repeatableStatus), tonumber(S.faction.repeatableClaimed) or 0)) end
            if S._factionUI.instaKillStatus and S._instaKill then
                S._factionUI.instaKillStatus:SetText(string.format("InstaKill: %s | Owned: %d/%d | Kills: %d", tostring(S._instaKill.status), S._instaKill.ownedNearby or 0, S._instaKill.totalNearby or 0, S._instaKill.kills or 0))
            end
            if S._factionUI.parryStatus and S._parryEngine then
                S._factionUI.parryStatus:SetText(string.format(
                    "Last: %s | P:%d (Perf:%d) D:%d (Ev:%d) | DB:%d Cal:%d Proj:%d | %dms",
                    tostring(S.parry.lastSource or "Idle"),
                    S.parry.parryCount or 0,
                    S.parry.perfectParryCount or 0,
                    S.parry.dodgeCount or 0,
                    S.parry.perfectEvadeCount or 0,
                    S._parryEngine.animCount or 0,
                    S._parryEngine.learnedCount or 0,
                    S._parryEngine.projDefCount or 0,
                    S._parryEngine.lastPingMs or 0
                ))
            end
            if S._lockOn and S._lockOn.updateStatus then
                S._lockOn.updateStatus()
            end
            lblAutoLive:SetText("[" .. ft.mode .. "] Status: " .. statusLine)
            lblIslandBoss:SetText(string.format("Island Boss: %s | Kills: %d | Chests: %d", tostring(S.islandBoss.status), S.islandBoss.killed, S.islandBoss.chestsLooted))
            lblStoryLive:SetText(string.format("Quest: %s | %s | Done: %d", tostring(S.story.currentQuest), tostring(S.story.currentTask), S.story.completedCount or 0))
            lblQuestLive:SetText(string.format("Story: %s | Outpost: %s", tostring(S.story.status), tostring(S.outpost.status)))
            lblShipLive:SetText(string.format("Ship: %s | Cycles: %d | Chests: %d", tostring(S.ship.status), S.ship.cycles, S.ship.chestsLooted))
            if S._factionUI.shipFaction then S._factionUI.shipFaction:SetText(shipFacLine) end
            lblFishLive:SetText(string.format("Fish: %s | Caught: %d | Angler Lv %s", tostring(S.fish.status), S.fish.caught, tostring(LocalPlayer:GetAttribute("AnglerLevel") or "-")))
            lblLootLive:SetText(string.format("Loot: %s | Chests: %d | Fruits: %d", tostring(S.world.hopStatus), S.world.chestsLooted, S.world.fruitsCollected))
            lblDealer:SetText("Stock: " .. tostring(S.world.dealerStatus))
            lblFruitNotif:SetText(string.format("Notifier: %s | Found: %d", tostring(S.fruitNotifier.status), S.fruitNotifier.detectedCount))
            lblAcct:SetText(string.format("%s [%s] | Lv %s | Beli %s | SP %s", LocalPlayer.Name, ft.mode, tostring(sd.Level or "-"), tostring(sd.Beli or "-"), tostring(sd.SP or 0)))
            lblHaki:SetText(hakiText)
            lblHakiTab:SetText(hakiText)
            if S._factionUI.hakiGateTab then S._factionUI.hakiGateTab:SetText(ft.hakiGateLine) end
            lblStats:SetText(string.format("Fish: %d (Angler %s) | Parries: %d | Chests: %d", S.fish.caught, tostring(LocalPlayer:GetAttribute("AnglerLevel") or "-"), S.parry.parryCount, S.world.chestsLooted))
            if window.ReportScriptHeartbeat then
                window:ReportScriptHeartbeat(statusLine ~= "Idle" and statusLine or ("Ready [" .. ft.mode .. "]"))
            end
            if window.SetFooterRight then
                local statsSvc = game:GetService("Stats")
                local pingItem = statsSvc and statsSvc.Network and statsSvc.Network.ServerStatsItem and statsSvc.Network.ServerStatsItem["Data Ping"]
                local ping = pingItem and math.floor(pingItem:GetValue()) or 0
                window:SetFooterRight(string.format("[%s]  v%s  %d ms", ft.mode, S.version, ping))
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
    library:Notify("Beverly Hub v" .. S.version .. " loaded!", 3.5)
    return true
end

local okUI, errUI = xpcall(buildUI, debug.traceback)
if not okUI then
    warn("[BeverlyHub FourBlues] UI build failed: " .. tostring(errUI))
end
