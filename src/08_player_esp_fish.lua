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

