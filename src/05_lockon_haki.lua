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

