-- Beverly Hub | THE FOUR BLUES v2.3.0
-- Built with BeverlyLIB + SaveManager (Modular src/ -> Single-File Bundle)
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
    version = "2.3.0",
    live = true,
    unloading = false,
    diagnostics = { errors = {}, counts = {} },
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
        leadMs = 38,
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
        playerRadar = false,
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

local function safePcall(tag, fn, ...)
    local ok, res = pcall(fn, ...)
    if not ok then
        local diag = S.diagnostics
        local key = tostring(tag or "General")
        diag.counts[key] = (diag.counts[key] or 0) + 1
        local msg = tostring(res)
        local dup = false
        for _, item in ipairs(diag.errors) do
            if item.tag == key and item.err == msg then
                item.count = (item.count or 1) + 1
                item.at = os.clock()
                dup = true
                break
            end
        end
        if not dup then
            if #diag.errors >= 15 then
                table.remove(diag.errors, 1)
            end
            table.insert(diag.errors, { tag = key, err = msg, at = os.clock(), count = 1 })
        end
    end
    return ok, res
end
API.GetDiagnostics = function() return S.diagnostics end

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

