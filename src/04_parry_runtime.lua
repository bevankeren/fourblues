        -- ====================================================================
        -- 2. EXACT GEOMETRY ENGINE (GroundTelegraph + Path + Accurate Front Melee Box)
        -- ====================================================================
        local FACE_BIND_NAME = "BeverlyParryFaceLock"
        PE.faceLockTarget = nil
        PE.faceLockUntil = 0
        PE.faceLockHitAt = math.huge
        PE.faceLockActive = false

        local function releaseFaceLock()
            PE.faceLockTarget = nil
            PE.faceLockUntil = 0
            PE.faceLockHitAt = math.huge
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

        local function applyFaceLockStep()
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
                pcall(function()
                    if hum.AutoRotate then hum.AutoRotate = false end
                    hrp.CFrame = CFrame.lookAt(hrp.Position, flat)
                end)
            end
        end

        pcall(function() RunService:UnbindFromRenderStep(FACE_BIND_NAME) end)
        RunService:BindToRenderStep(FACE_BIND_NAME, Enum.RenderPriority.Character.Value + 5, function()
            if not S.live or S.unloading or E.FourBluesLoadEpoch ~= loadEpoch then
                PE.unbindFaceLock()
                return
            end
            applyFaceLockStep()
        end)

        local function facePosition(targetPos, lockDur, hitAt)
            if not S.parry.autoFace or not targetPos then return end
            local now = os.clock()
            if hitAt and PE.faceLockActive and now < (PE.faceLockUntil or 0) and (PE.faceLockHitAt or math.huge) < (hitAt - 0.03) then
                return
            end
            local hrp = getHRP()
            if hrp then
                local flat = Vector3.new(targetPos.X, hrp.Position.Y, targetPos.Z)
                if (flat - hrp.Position).Magnitude > 0.4 then
                    hrp.CFrame = CFrame.lookAt(hrp.Position, flat)
                end
            end
            PE.faceLockTarget = targetPos
            PE.faceLockHitAt = hitAt or now
            PE.faceLockUntil = math.max(PE.faceLockUntil or 0, now + (lockDur or 0.16))
        end

        local function faceAttacker(attacker, lockDur, hitAt)
            if not S.parry.autoFace or not attacker then return end
            local now = os.clock()
            if hitAt and PE.faceLockActive and now < (PE.faceLockUntil or 0) and (PE.faceLockHitAt or math.huge) < (hitAt - 0.03) then
                return
            end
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
            PE.faceLockHitAt = hitAt or now
            PE.faceLockUntil = math.max(PE.faceLockUntil or 0, now + (lockDur or 0.16))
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

        local function evalGroundLane(lane, myPos, myVelXZ, dtPred)
            if not lane or not myPos then return false, nil, 0 end
            local center = lane.originPos + lane.fwd * (lane.range * 0.5 + lane.offset)
            local padL, padW = 1.8, 1.6
            local halfL = (lane.range * 0.5) + padL
            local halfW = (lane.width * 0.5) + padW

            local function testPt(pt)
                local rel = pt - center
                if math.abs(rel.Y) > 16 then return false, 0, 0 end
                local relFlat = Vector3.new(rel.X, 0, rel.Z)
                local fd = relFlat:Dot(lane.fwd)
                local sd = relFlat:Dot(lane.right)
                return (math.abs(fd) <= halfL) and (math.abs(sd) <= halfW), fd, sd
            end

            local inNow, _, sdNow = testPt(myPos)
            local inPred = false
            if not inNow and myVelXZ and dtPred and dtPred > 0.01 and myVelXZ.Magnitude > 1.5 then
                inPred = testPt(myPos + myVelXZ * dtPred)
            end
            local inLane = inNow or inPred
            local sideSign = (sdNow >= 0) and 1 or -1
            local evadeDir = (lane.right * sideSign + (-lane.fwd * 0.2)).Unit
            local exitDist = math.clamp((halfW - math.abs(sdNow)) + 4.0, 5, 16)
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

        local function snapshotGroundTelegraph(attacker, fallbackRange)
            if not attacker or not attacker.Parent then return nil end
            local shape = attacker:GetAttribute("GroundTelegraphShape")
            if type(shape) ~= "string" or shape == "" then return nil end
            local srvNow = Workspace:GetServerTimeNow()
            local gtKind = attacker:GetAttribute("TelegraphKind")
            if gtKind ~= nil and not isCombatTelegraphKind(gtKind) then return nil end
            local activeUntil = attacker:GetAttribute("TelegraphActiveUntil")
            local holdUntil = attacker:GetAttribute("TelegraphHoldUntil")
            local fresh = (type(activeUntil) ~= "number" or activeUntil >= (srvNow - 0.18))
                or (type(holdUntil) == "number" and holdUntil >= (srvNow - 0.08))
            if not fresh then return nil end

            local aHrp = attacker:IsA("Model") and attacker:FindFirstChild("HumanoidRootPart") or nil
            local aPos = aHrp and aHrp.Position or getModelPosition(attacker)
            if not aPos then return nil end

            local originAttr = attacker:GetAttribute("GroundTelegraphOrigin")
            local originPos = (typeof(originAttr) == "CFrame") and originAttr.Position or aPos
            local baseLook = (typeof(originAttr) == "CFrame") and originAttr.LookVector
                or (aHrp and aHrp.CFrame.LookVector or Vector3.new(0, 0, -1))

            local trackTarget = attacker:GetAttribute("GroundTelegraphTrackTarget")
            local trackMode = attacker:GetAttribute("GroundTelegraphTrackMode")
            local lockedAt = tonumber(attacker:GetAttribute("GroundTelegraphLockedAt")) or 0
            if type(trackTarget) == "string" and trackTarget ~= "" and (lockedAt <= 0 or srvNow < lockedAt) then
                local ents = Workspace:FindFirstChild("Entities")
                local tModel = (ents and ents:FindFirstChild(trackTarget)) or (trackTarget == LocalPlayer.Name and getChar()) or nil
                local tPos = tModel and getModelPosition(tModel) or nil
                if tPos then
                    if trackMode == "At" then
                        originPos = tPos
                    else
                        originPos = aPos
                        local d = Vector3.new(tPos.X - aPos.X, 0, tPos.Z - aPos.Z)
                        if d.Magnitude > 0.05 then baseLook = d.Unit end
                    end
                end
            end

            local fwd = Vector3.new(baseLook.X, 0, baseLook.Z)
            if fwd.Magnitude < 0.01 then fwd = Vector3.new(0, 0, -1) else fwd = fwd.Unit end

            local lowShape = string.lower(shape)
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

            return {
                shape = shape,
                lowShape = lowShape,
                originPos = originPos,
                fwd = fwd,
                right = right,
                range = tonumber(attacker:GetAttribute("GroundTelegraphRange")) or fallbackRange or S.parry.range or 22,
                width = tonumber(attacker:GetAttribute("GroundTelegraphWidth")) or 10,
                arcDeg = tonumber(attacker:GetAttribute("GroundTelegraphArcDegrees")) or 90,
                anchor = string.lower(tostring(attacker:GetAttribute("GroundTelegraphOriginAnchor") or "forward")),
                scalarOff = scalarOff,
                activeUntil = activeUntil,
                holdUntil = holdUntil,
                kind = gtKind,
            }
        end

        local function evalAttackHitbox(attacker, customRange, isAoe, requireFacing, customWidth, remSec, lungeBonus, isDashMove, gtSnapshot)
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

            local rawMyVel = hrp.AssemblyLinearVelocity
            local myVelXZ = Vector3.new(rawMyVel.X, 0, rawMyVel.Z)
            if myVelXZ.Magnitude > 120 then myVelXZ = Vector3.zero end
            local pingSec = S.parry.pingComp and getPingSec() or 0
            local dtPred = (S.parry.predictVelocity and type(remSec) == "number") and math.clamp(remSec, 0, 0.25) or 0
            local myPosNow = hrp.Position
            local myPosPred = (dtPred > 0.01 and myVelXZ.Magnitude > 1.5) and (myPosNow + myVelXZ * dtPred) or nil
            local myPosLag = (pingSec > 0.015 and myVelXZ.Magnitude > 2.5 and rawDist <= 16.5 and not isDashMove)
                and (myPosNow - myVelXZ * math.clamp(pingSec * 0.55, 0, 0.11)) or nil

            -- 1. Exact GroundTelegraphPath lanes
            local srvNow = Workspace:GetServerTimeNow()
            if S.parry.hitboxCheck then
                local lanes = parseGroundPath(attacker)
                if lanes then
                    for _, lane in ipairs(lanes) do
                        if lane.hitAtServer >= (srvNow - 0.16) then
                            local inL, evDir, exDist = evalGroundLane(lane, myPosNow, myVelXZ, dtPred)
                            if inL then
                                PE.lastHitboxInfo = string.format("Path(%.0fx%.0f) IN", lane.range, lane.width)
                                return true, evDir, "Path", rawDist, exDist
                            end
                        end
                    end
                end
            end

            -- 2. Exact GroundTelegraphShape (100% matching GroundTelegraph.lua; NO trackingUs bypass!)
            local gt = S.parry.hitboxCheck and (snapshotGroundTelegraph(attacker, customRange) or gtSnapshot) or nil
            if gt then
                local lowShape = gt.lowShape
                local originPos = gt.originPos
                local fwd = gt.fwd
                local right = gt.right
                local gtRange = gt.range
                local gtWidth = gt.width
                local gtArc = gt.arcDeg
                local anchor = gt.anchor
                local scalarOff = gt.scalarOff

                local gtDy = math.abs(myPosNow.Y - originPos.Y)
                if gtDy > 16 then
                    return false, awayFlat, gt.shape .. ":HighY", rawDist, 0
                end

                if lowShape == "box" or lowShape == "rectangle" or lowShape == "line" then
                    local center = (anchor ~= "mob" and anchor ~= "center")
                        and (originPos + fwd * (gtRange * 0.5 + scalarOff))
                        or originPos
                    local halfL = (gtRange * 0.5) + 1.8
                    local halfW = (gtWidth * 0.5) + 1.6
                    local function testGTBox(pt)
                        local rf = Vector3.new(pt.X - center.X, 0, pt.Z - center.Z)
                        local fd, sd = rf:Dot(fwd), rf:Dot(right)
                        return (math.abs(fd) <= halfL) and (math.abs(sd) <= halfW), sd
                    end
                    local inNow, sd1 = testGTBox(myPosNow)
                    local inPred = (not inNow and myPosPred) and testGTBox(myPosPred) or false
                    local inBox = inNow or inPred
                    local sideSign = (sd1 >= 0) and 1 or -1
                    local evadeDir = (right * sideSign + (-fwd * 0.2)).Unit
                    local exitDist = math.clamp((halfW - math.abs(sd1)) + 4.5, 5, 17)
                    PE.lastHitboxInfo = string.format("Box(%.0fx%.0f)%s", gtRange, gtWidth, inBox and " IN" or " OUT")
                    return inBox, evadeDir, "Box", rawDist, exitDist

                elseif lowShape == "cone" or lowShape == "wedge" or lowShape == "arc" then
                    local apex = originPos + fwd * scalarOff
                    local r = gtRange + 1.8
                    local halfRad = math.rad(math.clamp(gtArc * 0.5 + 5, 10, 175))
                    local cosHalf = math.cos(halfRad)
                    local function testGTCone(pt)
                        local rf = Vector3.new(pt.X - apex.X, 0, pt.Z - apex.Z)
                        local d = rf.Magnitude
                        local dot = (d > 0.05) and rf.Unit:Dot(fwd) or 1
                        return (d <= r) and (d <= 3.5 or dot >= cosHalf), rf:Dot(right), d
                    end
                    local inNow, sd1, d1 = testGTCone(myPosNow)
                    local inPred = (not inNow and myPosPred) and testGTCone(myPosPred) or false
                    local inLag = (not inNow and not inPred and myPosLag) and testGTCone(myPosLag) or false
                    local inCone = inNow or inPred or inLag
                    local sideSign = (sd1 >= 0) and 1 or -1
                    local evadeDir = (right * sideSign + (-fwd * 0.35)).Unit
                    local exitDist = math.clamp((r - d1) * 0.6 + 6.5, 6, 17)
                    PE.lastHitboxInfo = string.format("Cone(%.0f/%d)%s", gtRange, math.floor(gtArc), inCone and " IN" or " OUT")
                    return inCone, evadeDir, "Cone", rawDist, exitDist

                else -- Circle
                    local center = originPos + fwd * scalarOff
                    local r = gtRange + 1.8
                    local function testGTCircle(pt)
                        local cFlat = Vector3.new(pt.X - center.X, 0, pt.Z - center.Z)
                        return cFlat.Magnitude <= r, cFlat.Magnitude, cFlat
                    end
                    local inNow, d1, cFlat = testGTCircle(myPosNow)
                    local inPred = (not inNow and myPosPred) and testGTCircle(myPosPred) or false
                    local inLag = (not inNow and not inPred and myPosLag) and testGTCircle(myPosLag) or false
                    local inCircle = inNow or inPred or inLag
                    local evadeDir = (d1 > 0.05) and cFlat.Unit or (-fwd)
                    local exitDist = math.clamp((r - d1) + 4.5, 6, 19)
                    PE.lastHitboxInfo = string.format("Circle(r%.0f)%s", gtRange, inCircle and " IN" or " OUT")
                    return inCircle, evadeDir, "Circle", d1, exitDist
                end
            end

            -- 3. Unified Accurate Melee / Skill Geometry (No double-counted lunge on long dashes!)
            local scale = getAttackerScale(attacker)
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
            local lungeAdd = 0
            if S.parry.predictVelocity and dtPred > 0.01 then
                if isDashMove and (customRange or 0) >= 16 then
                    lungeAdd = 0
                elseif isDashMove then
                    lungeAdd = math.min(tonumber(lungeBonus) or 4.0, 5.0)
                elseif movingToward then
                    lungeAdd = math.min(tonumber(lungeBonus) or 1.6, 2.5)
                end
            end

            if isAoe then
                local effR = (customRange or S.parry.range or 18) * math.max(1, scale * 0.85) + 1.6 + (lungeAdd * 0.5)
                local bestD = flatRaw.Magnitude
                local function testAoePt(pt)
                    local d1 = Vector3.new(pt.X - aPos.X, 0, pt.Z - aPos.Z).Magnitude
                    local d2 = Vector3.new(pt.X - predPos.X, 0, pt.Z - predPos.Z).Magnitude
                    local md = math.min(d1, d2)
                    if md < bestD then bestD = md end
                    return md <= effR
                end
                local inAoe = (dy <= 14) and (testAoePt(myPosNow)
                    or (myPosPred and testAoePt(myPosPred))
                    or (myPosLag and testAoePt(myPosLag))
                    or false)
                local exitDist = math.clamp((effR - bestD) + 4.5, 6, 17)
                return inAoe, awayFlat, "AoE", bestD, exitDist
            end

            local reach = (customRange or 9.2) * math.max(1, scale * 0.88) + lungeAdd
            local isCloseMelee = (not isDashMove and (customRange or 9.2) <= 12.5)
            local backOverlap = (customWidth and customWidth <= 4.5) and 1.0 or (1.8 * scale)
            local sidePad = (customWidth and customWidth <= 5.0) and 1.0 or (isDashMove and 1.2 or (isCloseMelee and 2.4 or 1.6))
            local boxW = ((customWidth or 6.6) * math.max(1, scale * 0.88)) + sidePad
            local halfW = boxW * 0.5

            if dy > (10 * scale) then
                return false, awayFlat, "HighY", rawDist, 0
            end

            if S.parry.hitboxCheck and requireFacing and aHrp then
                local aLook = Vector3.new(aHrp.CFrame.LookVector.X, 0, aHrp.CFrame.LookVector.Z)
                local fwd = (aLook.Magnitude > 0.05) and aLook.Unit or Vector3.new(0, 0, -1)
                local right = Vector3.new(-fwd.Z, 0, fwd.X)

                local function testBoxAt(basePos, pt)
                    local rf = Vector3.new(pt.X - basePos.X, 0, pt.Z - basePos.Z)
                    local fd = rf:Dot(fwd)
                    local sd = rf:Dot(right)
                    return (fd >= -backOverlap) and (fd <= reach) and (math.abs(sd) <= halfW), fd, sd
                end

                local inCur, fd1, sd1 = testBoxAt(aPos, myPosNow)
                local inBox = inCur
                if not inBox and predPos ~= aPos then
                    inBox = testBoxAt(predPos, myPosNow)
                end
                if not inBox and myPosPred then
                    inBox = testBoxAt(aPos, myPosPred) or (predPos ~= aPos and testBoxAt(predPos, myPosPred))
                end
                if not inBox and myPosLag then
                    inBox = testBoxAt(aPos, myPosLag) or (predPos ~= aPos and testBoxAt(predPos, myPosLag))
                end
                if not inBox and isCloseMelee and rawDist <= (reach * 0.92) and fd1 >= -1.8 and flatRaw.Magnitude > 0.05 and flatRaw.Unit:Dot(fwd) >= 0.55 then
                    inBox = true
                end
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

            -- Multi-attacker protection: only ExtendWindow for a different attacker if their impact lands inside our fresh Perfect Parry window!
            local isMultiHit = (opts and opts.multiHit == true)
            local lastCtx = PE.lastDefendCtx
            local isDifferentAttacker = (attacker ~= nil and lastCtx ~= nil and lastCtx.attacker ~= nil and lastCtx.attacker ~= attacker)
            local isDodgeOverride = (actionType == "Dodge" and lastCtx ~= nil and lastCtx.actionType == "Block")
            local winAge = now - (PE.parryWindowStartedAt or 0)
            local impactAt = (opts and opts.impactAt) or (now + 0.065)
            local canExtend = false
            if actionType == "Block" and PE.parryWindowActive then
                if isDifferentAttacker then
                    canExtend = (winAge < 0.055) and ((impactAt - PE.parryWindowStartedAt) <= 0.115)
                else
                    local extCutoff = isMultiHit and 0.085 or 0.14
                    canExtend = (winAge < extCutoff)
                end
            end

            if canExtend then
                local extHold = math.clamp(holdSec, 0.09, 0.24)
                if opts and opts.facePos then facePosition(opts.facePos, extHold + 0.04, impactAt) else faceAttacker(attacker, extHold + 0.04, impactAt) end
                if isDifferentAttacker then
                    PE.windowCoveredUntil = math.max(PE.windowCoveredUntil or 0, impactAt + 0.04)
                end
                if attacker and lastCtx and lastCtx.attacker ~= attacker then
                    local extAct = PE.activeAnims[attacker]
                    lastCtx.attacker = attacker
                    lastCtx.source = tostring(sourceLabel or actionType)
                    lastCtx.animId = (opts and opts.animId) or (extAct and extAct.id) or nil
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

            local minGlobalGap = isDodgeOverride and 0 or (isDifferentAttacker and 0.045 or (isMultiHit and 0.075 or 0.11))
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
                    if opts and opts.isDashEvade and S.parry.smartEvade and evadeDir then
                        performSmartEvadeStep(char, evadeDir, exitDist)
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
            if opts and opts.facePos then facePosition(opts.facePos, holdSec + 0.04, impactAt) else faceAttacker(attacker, holdSec + 0.04, impactAt) end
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
            local retapAge = isDifferentAttacker and 0.055 or (isMultiHit and 0.085 or 0.14)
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
                        if prio >= 2 and ((ex.priority or 1) <= 1 or ex.isFallback) then
                            ex.cancelled = true
                        else
                            local dt = math.abs((ex.hitAt or now) - (spec.hitAt or now))
                            if spec.attackId and ex.attackId == spec.attackId and (not spec.laneKey or ex.laneKey == spec.laneKey) then
                                if prio >= (ex.priority or 1) then
                                    ex.hitAt = spec.hitAt
                                    if ex.forceDodge or spec.forceDodge then
                                        ex.forceDodge = true
                                        ex.actionType = "Dodge"
                                    else
                                        ex.actionType = spec.actionType
                                    end
                                    ex.source = spec.source
                                    ex.priority = prio
                                    ex.holdUntil = spec.holdUntil or ex.holdUntil
                                    if spec.gtSnapshot then
                                        ex.gtSnapshot = spec.gtSnapshot
                                    end
                                    if spec.hasGroundGeo then
                                        ex.range = spec.range or ex.range
                                        ex.aoe = spec.aoe == true
                                        ex.requireFacing = spec.requireFacing ~= false
                                    end
                                    ex.holdSec = spec.holdSec or ex.holdSec
                                end
                                return ex
                            elseif spec.fromTelegraph and ex.isMultiFollowup and dt <= 0.35 then
                                ex.hitAt = spec.hitAt
                                if ex.forceDodge or spec.forceDodge then
                                    ex.forceDodge = true
                                    ex.actionType = "Dodge"
                                else
                                    ex.actionType = spec.actionType
                                end
                                if spec.gtSnapshot then ex.gtSnapshot = spec.gtSnapshot end
                                return ex
                            elseif dt <= 1.25 and not (spec.laneKey and ex.laneKey) and not (spec.fixedPos and ex.fixedPos) then
                                if prio > (ex.priority or 1) then
                                    -- Preserve exact AnimID hitbox geometry, dash metadata & multi-hit chain when upgrading!
                                    if not spec.hasGroundGeo and ex.animId then
                                        ex.hitAt = spec.hitAt
                                        if ex.forceDodge or spec.forceDodge then
                                            ex.forceDodge = true
                                            ex.actionType = "Dodge"
                                        elseif spec.fromTelegraph then
                                            ex.actionType = spec.actionType
                                        elseif ex.actionType ~= "Dodge" then
                                            ex.actionType = spec.actionType
                                        end
                                        ex.source = spec.source .. "(" .. tostring(ex.animName or ex.animId) .. ")"
                                        ex.priority = prio
                                        ex.holdSec = spec.holdSec or ex.holdSec
                                        ex.holdUntil = spec.holdUntil or ex.holdUntil
                                        return ex
                                    end
                                    if ex.multiHitsLeft and ex.multiHitsLeft > 1 and not spec.multiHits then
                                        spec.multiHits = ex.multiHitsLeft
                                        spec.multiInterval = ex.multiInterval
                                        spec.multiIntervals = ex.multiIntervals
                                    end
                                    if ex.isDashMove and not spec.isDashMove then
                                        spec.isDashMove = true
                                    end
                                    if ex.forceDodge then
                                        spec.forceDodge = true
                                        spec.actionType = "Dodge"
                                    end
                                    spec.dashSpeed = spec.dashSpeed or ex.dashSpeed
                                    spec.dashMaxDur = spec.dashMaxDur or ex.dashMaxDur
                                    spec.contactRange = spec.contactRange or ex.contactRange
                                    spec.chargeReleaseDelay = spec.chargeReleaseDelay or ex.chargeReleaseDelay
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
                forceDodge = spec.forceDodge == true,
                source = spec.source or "Unknown",
                priority = prio,
                isFallback = spec.isFallback == true,
                fromTelegraph = spec.fromTelegraph == true,
                gtSnapshot = spec.gtSnapshot,
                holdUntil = spec.holdUntil,
                range = spec.range,
                width = spec.width,
                lunge = spec.lunge or 1.6,
                isDashMove = spec.isDashMove == true,
                dashSpeed = spec.dashSpeed,
                dashMaxDur = spec.dashMaxDur,
                contactRange = spec.contactRange,
                dashTracking = false,
                dashStartAt = nil,
                dashExpireAt = nil,
                isChargeSkill = spec.isChargeSkill == true,
                chargeReleaseDelay = spec.chargeReleaseDelay,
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
            if evKind == "TELEGRAPH" and act.entry.isDashMove == true then return act.id, nil end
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
            applyFaceLockStep()
            if #PE.pending == 0 then return end
            if not S.parry.autoParry then
                table.clear(PE.pending)
                return
            end

            local now = os.clock()
            local pingSec = S.parry.pingComp and getPingSec() or 0
            local leadSec = math.clamp(((S.parry.leadMs or 38) / 1000) + (pingSec * 0.45), 0.030, 0.28)
            local char = getChar()
            local myState = char and char:GetAttribute("ServerState") or nil
            local hrp = getHRP(char)

            if #PE.pending > 1 then
                table.sort(PE.pending, function(a, b)
                    local ta = a.dashTracking and (now + 0.02) or (a.hitAt or math.huge)
                    local tb = b.dashTracking and (now + 0.02) or (b.hitAt or math.huge)
                    if math.abs(ta - tb) < 0.04 then
                        if a.actionType == "Dodge" and b.actionType ~= "Dodge" then return true end
                        if b.actionType == "Dodge" and a.actionType ~= "Dodge" then return false end
                        return (a.priority or 1) > (b.priority or 1)
                    end
                    return ta < tb
                end)
            end

            local i = 1
            while i <= #PE.pending do
                local item = PE.pending[i]
                local remove = false
                local curSpd = 1

                if item.cancelled then
                    remove = true
                elseif item.attacker and not isAttackerAliveAndActive(item.attacker) then
                    remove = true
                elseif item.isFallback and item.attacker then
                    local actNow = PE.activeAnims[item.attacker]
                    local hasPlayingAnim = false
                    if actNow and actNow.track then
                        pcall(function() hasPlayingAnim = actNow.track.IsPlaying end)
                    end
                    if hasPlayingAnim or hasFreshGroundTelegraph(item.attacker) then
                        remove = true
                    else
                        for _, other in ipairs(PE.pending) do
                            if other ~= item and not other.cancelled and other.attacker == item.attacker and (other.priority or 1) >= 2 then
                                remove = true
                                break
                            end
                        end
                    end
                end

                if not remove and item.attacker then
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
                        local releaseDelay = item.chargeReleaseDelay or (item.wasCritCharging and 0.10 or 0.045)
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
                        if not playing and not item.isMultiFollowup and not item.dashTracking then
                            local keepForFlight = (item.projVel ~= nil) and ((item.hitAt - now) > -0.04) and ((item.hitAt - now) <= 0.45)
                            if not keepForFlight then
                                remove = true
                            end
                        elseif playing then
                            curSpd = math.max(0.4, tSpd)
                            if not isChargingNow and not item.dashTracking and item.priority < 3 and item.hitFrac and tLen > 0.10 and tSpd > 0.05 and not item.isMultiFollowup then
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
                    if item.dashTracking then
                        local aHrp = item.attacker and item.attacker:IsA("Model") and item.attacker:FindFirstChild("HumanoidRootPart") or nil
                        if now > (item.dashExpireAt or 0) or not aHrp or not hrp then
                            remove = true
                        else
                            local rawAVel = aHrp.AssemblyLinearVelocity
                            local aVelXZ = Vector3.new(rawAVel.X, 0, rawAVel.Z)
                            local dtFrame = item.prevAt and (now - item.prevAt) or 0
                            local empVel = (item.prevPos and dtFrame > 0.005)
                                and (Vector3.new(aHrp.Position.X - item.prevPos.X, 0, aHrp.Position.Z - item.prevPos.Z) / dtFrame)
                                or Vector3.zero
                            item.prevPos = aHrp.Position
                            item.prevAt = now
                            local liveVel = (aVelXZ.Magnitude >= empVel.Magnitude) and aVelXZ or empVel
                            local liveSpd = liveVel.Magnitude

                            local rawMyVel = hrp.AssemblyLinearVelocity
                            local myVelXZ = Vector3.new(rawMyVel.X, 0, rawMyVel.Z)
                            if myVelXZ.Magnitude > 120 then myVelXZ = Vector3.zero end

                            local dashDir
                            if liveSpd >= 12 then
                                dashDir = liveVel.Unit
                            else
                                local liveGT = snapshotGroundTelegraph(item.attacker, item.range)
                                if liveGT and liveGT.fwd then
                                    dashDir = liveGT.fwd
                                else
                                    local lv = Vector3.new(aHrp.CFrame.LookVector.X, 0, aHrp.CFrame.LookVector.Z)
                                    dashDir = (lv.Magnitude > 0.05) and lv.Unit or Vector3.new(0, 0, -1)
                                end
                            end
                            local dashRight = Vector3.new(-dashDir.Z, 0, dashDir.X)
                            local relNow = Vector3.new(hrp.Position.X - aHrp.Position.X, 0, hrp.Position.Z - aHrp.Position.Z)
                            local alongNow = relNow:Dot(dashDir)
                            local perpNow = math.abs(relNow:Dot(dashRight))

                            if alongNow < -4.0 and liveSpd >= 12 then
                                remove = true
                            else
                                local closingSpd = (liveSpd >= 12) and (liveVel - myVelXZ):Dot(dashDir) or (item.dashSpeed or 65)
                                local contactR = item.contactRange or 9.5
                                local corridorHalfW = ((item.width or 7.5) * 0.5) + 1.1
                                local dy = math.abs(hrp.Position.Y - aHrp.Position.Y)
                                local dashEta = (closingSpd > 8) and math.max(0, (alongNow - contactR) / closingSpd) or 9.9
                                local dtP = math.clamp(dashEta, 0, 0.25)
                                local relPred = relNow + myVelXZ * dtP
                                local alongPred = relPred:Dot(dashDir)
                                local perpPred = math.abs(relPred:Dot(dashRight))

                                local inCorridor = (dy <= 10)
                                    and (alongNow >= -2.5)
                                    and (alongNow <= (item.range or 36) + 5.0)
                                    and ((perpNow <= corridorHalfW) or (perpPred <= corridorHalfW and alongPred >= -2.5))

                                if inCorridor and (closingSpd > 8 or alongNow <= contactR) then
                                    if dashEta <= 0.36 and S.parry.pauseM1ForParry then
                                        S.parry.parryingUntil = math.max(S.parry.parryingUntil or 0, now + dashEta + 0.14)
                                    end
                                    if S.parry.autoFace and item.actionType == "Block" and dashEta <= (leadSec + 0.12) then
                                        faceAttacker(item.attacker, math.max(0.16, dashEta + 0.10))
                                    end
                                    local dashTriggerWin = (item.actionType == "Dodge") and math.max(leadSec + 0.09, 0.17) or leadSec
                                    local closeSafety = (relNow.Magnitude <= contactR and dy <= 10 and alongNow >= -2.5 and perpNow <= corridorHalfW)
                                    if dashEta <= dashTriggerWin or closeSafety then
                                        local isMultiChain = (item.multiHitsLeft > 1)
                                        local rawInt = (item.multiIntervals and item.multiIntervals[item.multiHitStep]) or item.multiInterval
                                        local scaledInt = (rawInt and rawInt > 0.08) and math.clamp(rawInt / curSpd, 0.11, 0.65) or 0
                                        local defHold = item.holdSec
                                        if isMultiChain and scaledInt > 0 then
                                            defHold = math.min((S.parry.holdMs or 130) / 1000, math.max(0.08, scaledInt - 0.045))
                                        end
                                        local sideSign = (relNow:Dot(dashRight) >= 0) and 1 or -1
                                        local evadeDir = (dashRight * sideSign + (-dashDir * 0.25)).Unit
                                        local exitDist = math.clamp((corridorHalfW - perpNow) + 4.5, 5, 14)
                                        local fired = executeDefense(item.actionType, item.attacker, item.source, {
                                            holdSec = defHold,
                                            facePos = item.fixedPos,
                                            evadeDir = evadeDir,
                                            exitDist = exitDist,
                                            animId = item.animId,
                                            hb = "DashIntercept",
                                            multiHit = isMultiChain,
                                            isDashEvade = (item.actionType == "Dodge"),
                                        })
                                        if fired then
                                            if item.multiHitsLeft > 1 and scaledInt > 0 then
                                                item.dashTracking = false
                                                item.multiHitsLeft = item.multiHitsLeft - 1
                                                item.multiHitStep = (item.multiHitStep or 1) + 1
                                                item.isMultiFollowup = true
                                                item.hitAt = now + math.min(dashEta, leadSec) + scaledInt
                                                item.holdSec = math.min((S.parry.holdMs or 130) / 1000, math.max(0.08, scaledInt - 0.045))
                                            else
                                                remove = true
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    else
                        local rem = item.hitAt - now
                        if rem < -0.14 or (now - item.createdAt) > 6.5 then
                            remove = true
                        else
                            local function checkHit(predRem)
                                if item.lane and hrp then
                                    local rawMyVel = hrp.AssemblyLinearVelocity
                                    local myVelXZ = Vector3.new(rawMyVel.X, 0, rawMyVel.Z)
                                    local inL, evDir, exDist = evalGroundLane(item.lane, hrp.Position, myVelXZ, math.clamp(predRem or 0, 0, 0.25))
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
                                    item.attacker, item.range, item.aoe, item.requireFacing, item.width, predRem, item.lunge, item.isDashMove, item.gtSnapshot
                                )
                                return inB, evDir, hbTag, exDist
                            end

                            -- Enter Dynamic Dash-Intercept mode if dash is launching from afar!
                            local enteredDashTrack = false
                            if item.isDashMove and not item.aoe and not item.fixedPos and not item.lane and not item.isMultiFollowup and rem <= leadSec and item.attacker and hrp then
                                local aPos = getModelPosition(item.attacker)
                                local contactR = item.contactRange or 9.5
                                if aPos and Vector3.new(hrp.Position.X - aPos.X, 0, hrp.Position.Z - aPos.Z).Magnitude > (contactR + 1.5) then
                                    item.dashTracking = true
                                    item.dashStartAt = now
                                    item.dashExpireAt = math.max(now + (item.dashMaxDur or 0.85), (item.holdUntil or 0) + 0.10)
                                    enteredDashTrack = true
                                end
                            end

                            if not enteredDashTrack then
                                -- Pre-impact M1 yield (~0.36s ahead) & Early ShiftLock-proof 360° pre-face (~120ms before Block!)
                                if rem <= 0.36 and rem > -0.05 then
                                    local inBox = checkHit(math.max(0, rem))
                                    if inBox then
                                        if S.parry.pauseM1ForParry then
                                            S.parry.parryingUntil = math.max(S.parry.parryingUntil or 0, item.hitAt + 0.12)
                                        end
                                        if S.parry.autoFace and item.actionType == "Block" and rem <= (leadSec + 0.12) then
                                            if item.fixedPos then
                                                facePosition(item.fixedPos, math.max(0.16, rem + 0.10), item.hitAt)
                                            elseif item.attacker then
                                                faceAttacker(item.attacker, math.max(0.16, rem + 0.10), item.hitAt)
                                            end
                                        end
                                    end
                                end

                                local triggerWin = (item.actionType == "Dodge") and math.max(leadSec + 0.08, 0.16) or leadSec
                                if rem <= triggerWin then
                                    local canDeferForIdle = (myState == "Attacking" or myState == "CriticalAttacking") and rem > -0.015
                                    if not canDeferForIdle then
                                        local inBox, evadeDir, hbTag, exitDist = checkHit(math.max(0, rem))
                                        if inBox then
                                            local act = item.forceDodge and "Dodge" or item.actionType
                                            if not item.forceDodge and item.attacker and item.attackId and item.attacker:GetAttribute("TelegraphAttackId") == item.attackId then
                                                local liveKind = item.attacker:GetAttribute("TelegraphKind")
                                                if type(liveKind) == "string" and liveKind ~= "" then
                                                    local liveAct = classifyTelegraphKind(liveKind, char)
                                                    if liveAct == "Dodge" then act = "Dodge" end
                                                end
                                            end
                                            if act == "Block" and item.source and string.find(item.source, "Guardbreak", 1, true) and isPostureCritical(char) then
                                                act = "Dodge"
                                            end
                                            local bilateralFacePos = item.fixedPos
                                            if act == "Block" and not bilateralFacePos and item.attacker and hrp then
                                                local p1 = getModelPosition(item.attacker)
                                                if p1 then
                                                    local u1 = Vector3.new(p1.X - hrp.Position.X, 0, p1.Z - hrp.Position.Z)
                                                    if u1.Magnitude > 0.2 then
                                                        u1 = u1.Unit
                                                        for _, other in ipairs(PE.pending) do
                                                            if other ~= item and not other.cancelled and other.actionType == "Block"
                                                                and other.attacker and other.attacker ~= item.attacker
                                                                and math.abs((other.hitAt or 0) - item.hitAt) <= 0.14 then
                                                                local p2 = getModelPosition(other.attacker)
                                                                if p2 and (p2 - hrp.Position).Magnitude <= ((other.range or 14) + 5) then
                                                                    local u2 = Vector3.new(p2.X - hrp.Position.X, 0, p2.Z - hrp.Position.Z)
                                                                    if u2.Magnitude > 0.2 then
                                                                        u2 = u2.Unit
                                                                        if u1:Dot(u2) > -0.75 then
                                                                            local midDir = (u1 + u2)
                                                                            if midDir.Magnitude > 0.05 then
                                                                                bilateralFacePos = hrp.Position + midDir.Unit * 10
                                                                            end
                                                                        end
                                                                    end
                                                                    break
                                                                end
                                                            end
                                                        end
                                                    end
                                                end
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
                                                facePos = bilateralFacePos,
                                                evadeDir = evadeDir,
                                                exitDist = exitDist,
                                                animId = item.animId,
                                                hb = hbTag,
                                                multiHit = isMultiChain,
                                                impactAt = item.hitAt,
                                            })
                                            if fired then
                                                if item.multiHitsLeft > 1 and scaledInt > 0 then
                                                    item.multiHitsLeft = item.multiHitsLeft - 1
                                                    item.multiHitStep = (item.multiHitStep or 1) + 1
                                                    item.isMultiFollowup = true
                                                    item.hitAt = math.max(now + 0.04, item.hitAt + scaledInt)
                                                    item.holdSec = math.min((S.parry.holdMs or 130) / 1000, math.max(0.08, scaledInt - 0.045))
                                                else
                                                    remove = true
                                                end
                                            elseif rem <= ((myState == "Stunned" or myState == "KnockedDown" or myState == "PostureBroken") and -0.055 or -0.02) then
                                                remove = true
                                            end
                                        elseif rem <= -0.075 then
                                            local d, f, s = getRelCoords(item.attacker)
                                            pushLog("SKIP", item.attacker, item.source, { animId = item.animId, dist = d, fwd = f, side = s, hb = hbTag, mySt = tostring(myState), note = hbTag })
                                            remove = true
                                        end
                                    end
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
                local prevState = char:GetAttribute("ServerState")
                addConn(char:GetAttributeChangedSignal("ServerState"):Connect(function()
                    if not S.live or S.unloading or E.FourBluesLoadEpoch ~= loadEpoch then return end
                    local curSt = char:GetAttribute("ServerState")
                    local wasCC = (prevState == "Stunned" or prevState == "KnockedDown" or prevState == "PostureBroken")
                    prevState = curSt
                    if not wasCC or not S.parry.autoParry then return end
                    if curSt == "Stunned" or curSt == "KnockedDown" or curSt == "PostureBroken" or curSt == "Unconscious" or curSt == "Dying" then return end
                    local now = os.clock()
                    local pingSec = S.parry.pingComp and getPingSec() or 0
                    local leadSec = math.clamp(((S.parry.leadMs or 38) / 1000) + (pingSec * 0.45), 0.030, 0.28)
                    local hrp = getHRP(char)
                    if not hrp then return end
                    for _, item in ipairs(PE.pending) do
                        if not item.cancelled and not item.dashTracking and item.hitAt then
                            local rem = item.hitAt - now
                            if rem <= (leadSec + 0.03) and rem >= -0.06 then
                                local inBox, evadeDir, hbTag, exitDist = evalAttackHitbox(
                                    item.attacker, item.range, item.aoe, item.requireFacing, item.width, math.max(0, rem), item.lunge, item.isDashMove, item.gtSnapshot
                                )
                                if inBox then
                                    local act = item.forceDodge and "Dodge" or item.actionType
                                    if executeDefense(act, item.attacker, item.source, {
                                        holdSec = item.holdSec,
                                        facePos = item.fixedPos,
                                        evadeDir = evadeDir,
                                        exitDist = exitDist,
                                        animId = item.animId,
                                        hb = hbTag,
                                        multiHit = item.isMultiFollowup or (item.multiHitsLeft > 1),
                                        impactAt = item.hitAt,
                                    }) then
                                        if item.multiHitsLeft <= 1 then item.cancelled = true end
                                        break
                                    end
                                end
                            end
                        end
                    end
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

                        local actAnim = PE.activeAnims[model]
                        local entry = actAnim and actAnim.entry or nil
                        local gtRange = tonumber(model:GetAttribute("GroundTelegraphRange")) or 0
                        local gtSnap = hasGeo and snapshotGroundTelegraph(model, gtRange) or nil
                        local isCircleGeo = (gtSnap and gtSnap.lowShape == "circle") or false
                        local rng = gtSnap and gtSnap.range or (hasGeo and math.max(S.parry.range or 28, gtRange + 6) or (entry and entry.range or 9.8))
                        local wid = (gtSnap and gtSnap.width) or (entry and entry.width) or 7.0
                        local lunge = (not gtSnap and entry and entry.lunge) or 1.8
                        local isAoe = forceAoE or isCircleGeo or (not gtSnap and entry and entry.aoe == true) or false
                        local isDash = forceDash or (entry and entry.isDashMove == true)
                            or (gtSnap and gtSnap.lowShape == "box" and gtSnap.range >= 20 and not (entry and entry.isProjCast)) or false
                        local effAct = (entry and entry.forceDodge) and "Dodge" or actionType
                        if useAttr and not isDash and label ~= "WhiteFlash:M1" then
                            hitAt = hitAt + 0.020
                        end

                        if useAttr then
                            calibrateFromEmpiricalImpact(model, hitAt, "TELEGRAPH")
                        end
                        enqueueThreat({
                            attacker = model,
                            attackId = atkId,
                            animId = actAnim and actAnim.id or nil,
                            animName = entry and entry.name or nil,
                            hitAt = hitAt,
                            actionType = effAct,
                            forceDodge = entry and entry.forceDodge == true,
                            source = label,
                            priority = 3,
                            fromTelegraph = true,
                            gtSnapshot = gtSnap,
                            hasGroundGeo = hasGeo,
                            range = rng,
                            width = wid,
                            lunge = lunge,
                            isDashMove = isDash,
                            dashSpeed = entry and entry.dashSpeed,
                            dashMaxDur = entry and entry.dashMaxDur,
                            contactRange = entry and entry.contactRange,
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
                        if S.parry.parryProjectiles and actE and actE.isProjCast and not actE.isGunM1 and not actE.aoe then
                            local hrp = getHRP()
                            local aPos = getModelPosition(model)
                            if hrp and aPos and Vector3.new(aPos.X - hrp.Position.X, 0, aPos.Z - hrp.Position.Z).Magnitude > 11.5 then
                                return
                            end
                        end
                        local rawDur = (type(duration) == "number" and duration > 0.03) and duration or 0.40
                        if rawDur >= 0.85 and not hasGT and mState ~= "Skill" then return end
                        local isM1Flash = (mState == "Attacking" and rawDur <= 0.28 and not hasGT and not (actE and actE.kind == "Crit"))
                        local estDur = isM1Flash and (rawDur * 0.25) or (rawDur * 0.80)
                        scheduleFromEffect(model, "Block", estDur, isM1Flash and "WhiteFlash:M1" or "WhiteFlash:Skill", false, rawDur + 0.15)
                    end)

                    wrap("TelegraphGlint", function(model, kind, duration)
                        if not model or model == getChar() then return end
                        local kStr = tostring(kind or (model:GetAttribute("TelegraphKind")) or "Parryable")
                        local act = classifyTelegraphKind(kStr)
                        if not act then return end
                        local srvNow = Workspace:GetServerTimeNow()
                        local activeUntil = model:GetAttribute("TelegraphActiveUntil")
                        if type(activeUntil) == "number" and (activeUntil - srvNow) > 0 and (activeUntil - srvNow) <= 3.0 then
                            scheduleFromEffect(model, act, activeUntil - srvNow, "Glint:" .. kStr, false, 3.0)
                            return
                        end
                        for _, ex in ipairs(PE.pending) do
                            if not ex.cancelled and ex.attacker == model and (ex.priority or 1) >= 2 then
                                return
                            end
                        end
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
                        local ctx = PE.lastDefendCtx
                        local att = (ctx and (now - ctx.at) <= 0.6 and ctx.attacker) or findNearestActiveAttacker(24)

                        PE.lastDefendGlobal = 0
                        table.clear(PE.lastDefendByAttacker)
                        PE.faceLockHitAt = math.huge

                        local nextImminentAtt = nil
                        local myHrp = getHRP()
                        for _, pend in ipairs(PE.pending) do
                            if not pend.cancelled and pend.actionType == "Block" and (pend.attacker ~= att or att == nil) and pend.hitAt then
                                local r = pend.hitAt - now
                                if r >= -0.02 and r <= 0.095 then
                                    local aPos = pend.attacker and getModelPosition(pend.attacker) or nil
                                    if not myHrp or not aPos or (aPos - myHrp.Position).Magnitude <= 16 then
                                        nextImminentAtt = pend.attacker
                                        break
                                    end
                                end
                            end
                        end

                        local keepCovered = (PE.windowCoveredUntil and (PE.windowCoveredUntil - now) > 0.01 and (PE.windowCoveredUntil - now) <= 0.12)
                            or (nextImminentAtt ~= nil)
                        if keepCovered then
                            if nextImminentAtt then
                                faceAttacker(nextImminentAtt, 0.12)
                            end
                            PE.blockToken = PE.blockToken + 1
                            local covToken = PE.blockToken
                            PE.windowCoveredUntil = 0
                            task.delay(0.075, function()
                                if S.live and not S.unloading and PE.blockToken == covToken then
                                    PE.parryWindowActive = false
                                    fireCharRemote("Block", false)
                                end
                            end)
                        else
                            PE.windowCoveredUntil = 0
                            PE.blockToken = PE.blockToken + 1
                            PE.parryWindowActive = false
                            releaseFaceLock()
                            fireCharRemote("Block", false)
                        end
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
                    if S.parry.parryProjectiles and entry.isProjCast and not entry.isGunM1 and not entry.aoe then
                        if Vector3.new(aPos.X - hrp.Position.X, 0, aPos.Z - hrp.Position.Z).Magnitude > 11.5 then
                            return
                        end
                    end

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
                        forceDodge = entry.forceDodge == true,
                        source = "Anim:" .. tostring(entry.name or idStr),
                        priority = 2,
                        hasGroundGeo = false,
                        range = effRange,
                        width = effWidth,
                        lunge = entry.lunge or 1.6,
                        isDashMove = entry.isDashMove == true,
                        dashSpeed = entry.dashSpeed,
                        dashMaxDur = entry.dashMaxDur,
                        contactRange = entry.contactRange,
                        isChargeSkill = entry.isChargeSkill == true,
                        chargeReleaseDelay = entry.chargeReleaseDelay,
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
                local gtSnap = hasGeo and snapshotGroundTelegraph(model, gtRange) or nil
                local isCircleGeo = (gtSnap and gtSnap.lowShape == "circle") or false
                local isAoe = isCircleGeo or (not gtSnap and entry and entry.aoe == true) or false
                local isDash = (entry and entry.isDashMove == true)
                    or (gtSnap and gtSnap.lowShape == "box" and gtSnap.range >= 20 and not (entry and entry.isProjCast)) or false
                local effAct = (entry and entry.forceDodge) and "Dodge" or act
                if not isDash then
                    hitAt = hitAt + 0.020
                end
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
                    actionType = effAct,
                    forceDodge = entry and entry.forceDodge == true,
                    source = "Telegraph:" .. kind,
                    priority = 3,
                    fromTelegraph = true,
                    gtSnapshot = gtSnap,
                    holdUntil = holdUntil,
                    hasGroundGeo = hasGeo,
                    range = (gtSnap and gtSnap.range) or (entry and entry.range or 10.5),
                    width = (gtSnap and gtSnap.width) or (entry and entry.width) or 7.2,
                    lunge = (not gtSnap and entry and entry.lunge) or 2.0,
                    isDashMove = isDash,
                    dashSpeed = entry and entry.dashSpeed,
                    dashMaxDur = entry and entry.dashMaxDur,
                    contactRange = entry and entry.contactRange,
                    aoe = isAoe,
                    requireFacing = not isAoe,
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

                -- Layer 3 Fallback: Generic ServerState swing (low priority=1, deferred 75ms, disabled for Boss skills!)
                addConn(model:GetAttributeChangedSignal("ServerState"):Connect(function()
                    if not S.live or S.unloading or not S.parry.autoParry or not S.parry.parryMelee then return end
                    local state = model:GetAttribute("ServerState")
                    if state ~= "Attacking" and state ~= "CriticalAttacking" and state ~= "Skill" then return end
                    if not isAttackerAliveAndActive(model) then return end
                    if state == "Skill" and (model:GetAttribute("MobRank") == "Boss" or model:GetAttribute("BossFatigueMax") ~= nil or model:GetAttribute("BossShares") ~= nil) then
                        return
                    end
                    if state == "Skill" and model:GetAttribute("SkillCharge") == true then return end
                    if state == "CriticalAttacking" and model:GetAttribute("HoldingCritical") == true then return end

                    local delayWait = 0.075
                    task.delay(delayWait, function()
                        if not S.live or S.unloading or E.FourBluesLoadEpoch ~= loadEpoch or not S.parry.autoParry or not S.parry.parryMelee then return end
                        if not model.Parent or model:GetAttribute("ServerState") ~= state then return end
                        if not isAttackerAliveAndActive(model) then return end
                        if hasFreshGroundTelegraph(model) then return end
                        local actNow = PE.activeAnims[model]
                        if actNow and actNow.entry and (os.clock() - (actNow.startedAt or 0)) <= 0.70 then
                            if state == "Skill" and actNow.entry.isSkill then return end
                            if state == "Attacking" and not actNow.entry.isSkill then return end
                        end
                        for _, ex in ipairs(PE.pending) do
                            if not ex.cancelled and ex.attacker == model and (ex.priority or 1) >= 2 then
                                return
                            end
                        end

                        local mRange = (state == "Skill") and (S.parry.range or 18) or 9.6
                        local hrp = getHRP()
                        local aPos = getModelPosition(model)
                        if not hrp or not aPos or (aPos - hrp.Position).Magnitude > (mRange + 6) then return end

                        local windupMs = (state == "CriticalAttacking") and (S.parry.critWindupMs or 420)
                            or (state == "Skill" and 400 or (S.parry.m1WindupMs or 360))
                        enqueueThreat({
                            attacker = model,
                            hitAt = os.clock() + math.max(0.08, (windupMs / 1000) - delayWait),
                            actionType = "Block",
                            source = "Fallback:" .. state,
                            priority = 1,
                            isFallback = true,
                            hasGroundGeo = false,
                            range = mRange,
                            width = 6.8,
                            lunge = (state == "CriticalAttacking" or state == "Skill") and 4.5 or 1.6,
                            isDashMove = (state == "CriticalAttacking"),
                            aoe = (state == "Skill"),
                            requireFacing = (state ~= "Skill"),
                        })
                    end)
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
                    local jetMod = findMod(skRoot, "Spearwing", "Jetstream")
                    hookTargetLock(jetMod, "Air1", 0.38, "Spearwing:JetstreamAir", 1, 0)
                    hookTargetLock(jetMod, "Air11", 0.38, "Spearwing:JetstreamAir11", 1, 0)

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

                    hookWindupBox(jetMod, "Windup", 0.34, "Spearwing:JetstreamGround", 26.0, 7.4, 15.0, true, false, 1, 0)
                    hookWindupBox(findMod(skRoot, "Three Sword", "Purgatory"), "Windup", 0.58, "3SS:Purgatory", 30, 9.5, 14, true, false, 1, 0)
                    hookModFn(findMod(skRoot, "Three Sword", "One Thousand Worlds"), "DisableVacuum", function(caster)
                        if caster and caster ~= getChar() then
                            enqueueThreat({
                                attacker = caster, hitAt = os.clock() + 0.12, actionType = "Block",
                                source = "3SS:OTWRelease", priority = 4, hasGroundGeo = false,
                                range = 34.0, width = 7.8, lunge = 22.0, contactRange = 8.0, dashSpeed = 155,
                                isDashMove = true, aoe = false, requireFacing = true,
                            })
                        end
                    end)
                    hookModFn(findMod(skRoot, "Spearwing", "Nimbus"), "Windup", function(caster)
                        if caster and caster ~= getChar() then
                            local hum = caster:FindFirstChildOfClass("Humanoid")
                            if hum and hum.FloorMaterial == Enum.Material.Air then
                                enqueueThreat({
                                    attacker = caster, hitAt = os.clock() + 0.30, actionType = "Block",
                                    source = "Spearwing:NimbusAirWindup", priority = 3, hasGroundGeo = false,
                                    range = 12.0, width = 10.5, lunge = 3.0, isDashMove = false,
                                    aoe = true, requireFacing = false,
                                })
                            end
                        end
                    end)
                    hookModFn(findMod(skRoot, "Spearwing", "Whirlwind"), "AirWind", function(caster, stage)
                        if caster and caster ~= getChar() then
                            local hits = math.clamp(tonumber(stage) or 1, 1, 4)
                            enqueueThreat({
                                attacker = caster, hitAt = os.clock() + 0.24, actionType = "Block",
                                source = "Spearwing:WhirlwindAir", priority = 3, hasGroundGeo = false,
                                range = 16.0, width = 14.5, lunge = 7.0, contactRange = 9.0, dashSpeed = 75,
                                isDashMove = true, aoe = true, requireFacing = false,
                                multiHits = hits, multiInterval = 0.14,
                            })
                        end
                    end)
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

                    local blCollierMod = findMod(skRoot, "Black Leg", "Collier")
                    hookModFn(blCollierMod, "Dash", function(caster)
                        if caster and caster ~= getChar() then
                            enqueueThreat({
                                attacker = caster, hitAt = os.clock() + 0.18, actionType = "Block",
                                source = "BlackLeg:CollierDash", priority = 3, hasGroundGeo = false,
                                range = 17.5, width = 6.8, lunge = 10.0, contactRange = 7.5, dashSpeed = 85,
                                isDashMove = true, aoe = false, requireFacing = true,
                            })
                        end
                    end)
                    hookModFn(blCollierMod, "Windup2", function(caster)
                        if caster and caster ~= getChar() then
                            enqueueThreat({
                                attacker = caster, hitAt = os.clock() + 0.24, actionType = "Block",
                                source = "BlackLeg:CollierAir", priority = 3, hasGroundGeo = false,
                                range = 16.5, width = 10.0, lunge = 8.0, contactRange = 8.5, dashSpeed = 80,
                                isDashMove = true, aoe = true, requireFacing = false,
                            })
                        end
                    end)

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
                    local tremorCoilAt = setmetatable({}, { __mode = "k" })
                    local gekishinMod = findMod(skRoot, "Tremor", "Gekishin")
                    hookModFn(gekishinMod, "Coil", function(caster)
                        if caster and caster ~= getChar() then
                            tremorCoilAt[caster] = os.clock()
                        end
                    end)
                    hookModFn(gekishinMod, "LetGo", function(caster)
                        if not caster or caster == getChar() then return end
                        local held = math.clamp(os.clock() - (tremorCoilAt[caster] or os.clock()), 0, 1.0)
                        tremorCoilAt[caster] = nil
                        if held >= 0.50 then
                            local act = classifyTelegraphKind("Guardbreak") or "Block"
                            enqueueThreat({
                                attacker = caster, hitAt = os.clock() + 0.14, actionType = act,
                                source = "Tremor:KaishinFull", priority = 4, hasGroundGeo = false,
                                range = 46, width = 16, lunge = 2, aoe = false, requireFacing = true,
                            })
                        elseif held >= 0.26 then
                            enqueueThreat({
                                attacker = caster, hitAt = os.clock() + 0.14, actionType = "Block",
                                source = "Tremor:KaishinHalf", priority = 4, hasGroundGeo = false,
                                range = 30, width = 9.5, lunge = 2, aoe = false, requireFacing = true,
                            })
                        else
                            enqueueThreat({
                                attacker = caster, hitAt = os.clock() + 0.12, actionType = "Block",
                                source = "Tremor:GekishinLow", priority = 4, hasGroundGeo = false,
                                range = 12, width = 6.5, lunge = 2, aoe = false, requireFacing = true,
                            })
                        end
                    end)
                    hookModFn(gekishinMod, "Step", function(caster, cf, studs, stepSec)
                        if caster and caster ~= getChar() and typeof(cf) == "CFrame" then
                            scheduleRayLane(caster, cf.Position, cf.LookVector, math.max(tonumber(studs) or 10, 6) + 6, tonumber(stepSec) or 0.10, 4.0, "Tremor:GekishinStep", "Block", false)
                        end
                    end)
                    hookModFn(gekishinMod, "Dive", function(caster, fromVec, toVec, diveSec)
                        if caster and caster ~= getChar() and typeof(fromVec) == "Vector3" and typeof(toVec) == "Vector3" then
                            local delta = toVec - fromVec
                            local dur = math.clamp(tonumber(diveSec) or 0.30, 0.08, 1.2)
                            scheduleRayLane(caster, fromVec, delta, math.max(delta.Magnitude, 8), dur, 5.5, "Tremor:QuakeHammerDive", "Block", false)
                            scheduleFixedZone(caster, toVec, os.clock() + dur, 10.5, "Tremor:QuakeHammerLand", "Block")
                        end
                    end)

                    hookModFn(findMod(skRoot, "Tremor", "Helmet Splitter"), "Lunge", function(caster, cf, dist, dur)
                        if caster and caster ~= getChar() and typeof(cf) == "CFrame" then
                            scheduleRayLane(caster, cf.Position, cf.LookVector, math.max(tonumber(dist) or 8, 6) + 4, math.clamp(tonumber(dur) or 0.15, 0.06, 0.6), 4.5, "Tremor:HelmetSplitterLunge", "Dodge", false)
                        end
                    end)

                    hookModFn(findMod(skRoot, "Tremor", "Tremor Wave"), "Windup", function(caster)
                        if caster and caster ~= getChar() then
                            local aPos = getModelPosition(caster)
                            if aPos then
                                scheduleFixedZone(caster, aPos, os.clock() + 0.35, 12.0, "Tremor:Wave", "Block")
                            end
                        end
                    end)

                    hookModFn(findMod(skRoot, "Tremor", "Shima Yurashi"), "Charge", function(caster, startSrv)
                        if not caster or caster == getChar() or type(startSrv) ~= "number" then return end
                        task.spawn(function()
                            local deadline = os.clock() + 1.3
                            while os.clock() < deadline and S.live and not S.unloading and caster.Parent and caster:GetAttribute("SkillCharge") == true do
                                local u = math.clamp((Workspace:GetServerTimeNow() - startSrv) / 1.0, 0, 1)
                                local r = 22 + 18 * u + 2.5
                                for _, pend in ipairs(PE.pending) do
                                    if not pend.cancelled and pend.attacker == caster and pend.animId == "82596115744180" then
                                        pend.range = r
                                        pend.width = r
                                    end
                                end
                                task.wait(0.08)
                            end
                        end)
                    end)

                    hookModFn(findMod(skRoot, "Tremor", "Shake the World"), "Charge", function(caster, startSrv)
                        if not caster or caster == getChar() or type(startSrv) ~= "number" then return end
                        task.spawn(function()
                            local deadline = os.clock() + 1.3
                            while os.clock() < deadline and S.live and not S.unloading and caster.Parent and caster:GetAttribute("SkillCharge") == true do
                                local u = math.clamp((Workspace:GetServerTimeNow() - startSrv) / 1.0, 0, 1)
                                local r = 20 + 8 * u + 2.5
                                for _, pend in ipairs(PE.pending) do
                                    if not pend.cancelled and pend.attacker == caster and pend.animId == "102674284735105" then
                                        pend.range = r
                                        pend.width = r
                                    end
                                end
                                task.wait(0.08)
                            end
                        end)
                    end)

                    hookModFn(findMod(skRoot, "Tremor", "Sea Quake"), "Hit", function(caster, cf, charge)
                        if not caster or caster == getChar() or typeof(cf) ~= "CFrame" then return end
                        for _, pend in ipairs(PE.pending) do
                            if not pend.cancelled and pend.attacker == caster and pend.animId == "84882108242262" then
                                pend.cancelled = true
                            end
                        end
                        local c = (type(charge) == "number") and charge or 0
                        local u = math.clamp(c, 0, 1)
                        local grow = math.min(1 + math.clamp(c - 1, 0, 15) * 0.2, 3)
                        local startDist = 54 + 72 * u
                        local scale = (1.8 + 1.2 * u) * grow
                        local wallHalfW = (30 * scale) * 0.5
                        local eruptR = (36 + 24 * u) * grow
                        local travelSec = startDist / 90
                        scheduleRayLane(caster, cf.Position + cf.RightVector * startDist, -cf.RightVector, startDist, travelSec, wallHalfW, "Tremor:SeaQuakeWallR", "Dodge", false)
                        scheduleRayLane(caster, cf.Position - cf.RightVector * startDist, cf.RightVector, startDist, travelSec, wallHalfW, "Tremor:SeaQuakeWallL", "Dodge", false)
                        scheduleFixedZone(caster, cf.Position, os.clock() + travelSec, eruptR + 2.5, "Tremor:SeaQuakeErupt", "Dodge")
                    end)

                    hookModFn(findMod(skRoot, "Tremor", "Bedrock"), "Counter", function(caster)
                        if caster and caster ~= getChar() then
                            local aPos = getModelPosition(caster)
                            if aPos then
                                scheduleFixedZone(caster, aPos, os.clock() + 0.24, 12.0, "Tremor:BedrockCounter", "Dodge")
                            end
                        end
                    end)

                    local function cancelCasterAnims(caster, idSet)
                        if not caster or type(idSet) ~= "table" then return end
                        for _, pend in ipairs(PE.pending) do
                            if not pend.cancelled and pend.attacker == caster and pend.animId and idSet[pend.animId] then
                                pend.cancelled = true
                            end
                        end
                    end

                    hookModFn(findMod(skRoot, "Flame", "Kagerou"), "Reappear", function(caster, _, toCF, target)
                        if caster and caster ~= getChar() and typeof(toCF) == "CFrame" then
                            local r = (target == getChar()) and 9.5 or 7.5
                            scheduleFixedZone(caster, toCF.Position, os.clock() + 0.15, r, "Flame:KagerouCounter", "Block")
                        end
                    end)
                    hookModFn(findMod(skRoot, "Flame", "Flame Emperor"), "SelfNova", function(caster, targetCF, radius)
                        if caster and caster ~= getChar() and typeof(targetCF) == "CFrame" then
                            scheduleFixedZone(caster, targetCF.Position, os.clock() + 0.18, (tonumber(radius) or 40) + 2, "Flame:SelfNova", "Dodge")
                        end
                    end)

                    local hikenMod = findMod(skRoot, "Flame", "Hiken")
                    hookModFn(hikenMod, "Jet", function(caster, cf, studs, slideSec)
                        if caster and caster ~= getChar() and typeof(cf) == "CFrame" and type(studs) == "number" then
                            cancelCasterAnims(caster, { ["130573545447950"] = true })
                            scheduleRayLane(caster, cf.Position, cf.LookVector, math.max(studs, 4) + 2.5, math.clamp(tonumber(slideSec) or 0.14, 0.08, 0.45), 3.1, "Flame:HikenJet", "Block", false)
                        end
                    end)
                    hookModFn(hikenMod, "Column", function(caster, cf, len, wid, isGiant)
                        if caster and caster ~= getChar() and typeof(cf) == "CFrame" and type(len) == "number" and type(wid) == "number" then
                            cancelCasterAnims(caster, { ["88016865476685"] = true, ["108668474428096"] = true, ["130573545447950"] = true })
                            local travelSec = math.max(len / 220, 0.10)
                            local act = isGiant and (classifyTelegraphKind("Guardbreak") or "Dodge") or "Block"
                            scheduleRayLane(caster, cf.Position, cf.LookVector, len, travelSec, (wid * 0.5) + 0.7, isGiant and "Flame:HikenGiant" or "Flame:HikenColumn", act, false)
                        end
                    end)

                    hookModFn(findMod(skRoot, "Flame", "Flame Hibashira"), "Mark", function(caster, cf, radius)
                        if caster and caster ~= getChar() and typeof(cf) == "CFrame" then
                            cancelCasterAnims(caster, { ["74079901145978"] = true })
                            scheduleFixedZone(caster, cf.Position, os.clock() + 0.20, math.clamp(tonumber(radius) or 5, 3, 14) + 1.5, "Flame:HibashiraMark", "Block")
                        end
                    end)

                    local enjomoMod = findMod(skRoot, "Flame", "Enjomo")
                    local enjomoSweptAt = setmetatable({}, { __mode = "k" })
                    local function checkEnjomoRing(caster, centerPos, radius, eta, label)
                        if not caster or caster == getChar() or typeof(centerPos) ~= "Vector3" then return end
                        local hrp = getHRP()
                        if not hrp then return end
                        local dXZ = Vector3.new(hrp.Position.X - centerPos.X, 0, hrp.Position.Z - centerPos.Z).Magnitude
                        local dY = math.abs(hrp.Position.Y - centerPos.Y)
                        if math.abs(dXZ - radius) <= 3.7 and dY <= 10.5 then
                            enqueueThreat({
                                attacker = caster, fixedPos = centerPos, hitAt = os.clock() + eta,
                                actionType = "Block", source = label, priority = 4, hasGroundGeo = true,
                                range = radius + 4.5, aoe = true, requireFacing = false,
                            })
                        end
                    end
                    hookModFn(enjomoMod, "Sweep", function(caster, sweepSec, radius)
                        if caster and caster ~= getChar() then
                            cancelCasterAnims(caster, { ["127534823530383"] = true })
                            local aPos = getModelPosition(caster)
                            if aPos then
                                local r = math.clamp(tonumber(radius) or 18, 12, 24)
                                local eta = math.clamp(tonumber(sweepSec) or 0.35, 0.08, 1.0)
                                enjomoSweptAt[caster] = os.clock()
                                checkEnjomoRing(caster, aPos, r, eta, "Flame:EnjomoRing")
                            end
                        end
                    end)
                    hookModFn(enjomoMod, "Rise", function(caster, pos, dur, radius)
                        if caster and caster ~= getChar() and typeof(pos) == "Vector3" then
                            cancelCasterAnims(caster, { ["127534823530383"] = true })
                            if (os.clock() - (enjomoSweptAt[caster] or 0)) > 0.6 then
                                checkEnjomoRing(caster, pos, math.clamp(tonumber(radius) or 18, 12, 24), 0.04, "Flame:EnjomoRise")
                            end
                        end
                    end)

                    hookModFn(findMod(skRoot, "Flame", "Flame Entei"), "Hurl", function(caster, startPos, endPos, radius, flightSec)
                        if caster and caster ~= getChar() and typeof(startPos) == "Vector3" and typeof(endPos) == "Vector3" then
                            cancelCasterAnims(caster, { ["113740938407349"] = true })
                            local r = math.clamp(tonumber(radius) or 10, 4, 95)
                            local delta = endPos - startPos
                            local dist = delta.Magnitude
                            local dur = (type(flightSec) == "number" and flightSec > 0) and math.clamp(flightSec, 0.06, 2.5) or math.clamp(dist / 80, 0.08, 2.0)
                            scheduleRayLane(caster, startPos, delta, math.max(dist, 4), dur, math.max(r * 0.35 + 2.0, 4.5), "Flame:EnteiFlight", "Dodge", false)
                            scheduleFixedZone(caster, endPos, os.clock() + dur, r + 2.5, "Flame:EnteiBurst", "Dodge")
                        end
                    end)

                    hookModFn(findMod(skRoot, "Flame", "Flame Higan"), "Final", function(caster, cf, endPos)
                        if caster and caster ~= getChar() and typeof(cf) == "CFrame" and typeof(endPos) == "Vector3" then
                            local delta = endPos - cf.Position
                            local len = math.clamp(delta.Magnitude, 4, 24)
                            local dur = math.max(len / 320, 0.05)
                            scheduleRayLane(caster, cf.Position, delta, len, dur, 2.8, "Flame:HiganFinal", "Block", false)
                        end
                    end)

                    hookWindupBox(findMod(skRoot, "Flame", "Flame Jujika"), "Windup", 0.35, "Flame:Jujika", 11.0, 8.0, 3.0, false, false, 1, 0)

                    local hotarubiMod = findMod(skRoot, "Flame", "Hotarubi")
                    local hotarubiStickUntil = setmetatable({}, { __mode = "k" })
                    local hotarubiStickDedupe = setmetatable({}, { __mode = "k" })
                    hookModFn(hotarubiMod, "Release", function(caster, token, launchSrv, fromVec, dirVec, charge, seed, targets)
                        if caster and caster ~= getChar() then
                            cancelCasterAnims(caster, { ["132440292280976"] = true })
                            local myC = getChar()
                            if myC and type(targets) == "table" and table.find(targets, myC) then
                                local c = math.clamp(tonumber(charge) or 0, 0, 1)
                                local flight = 0.42 - 0.08 * c
                                local acqR = 28 + 12 * c
                                enqueueThreat({
                                    attacker = caster, hitAt = os.clock() + flight, actionType = "Block",
                                    source = "Flame:HotarubiSwarm", priority = 4, hasGroundGeo = true,
                                    range = acqR + 6, aoe = true, requireFacing = false,
                                    multiHits = 3, multiInterval = 0.12,
                                })
                            end
                        end
                    end)
                    hookModFn(hotarubiMod, "Stick", function(caster, token, moteIdx, victim, fuseSec)
                        local myC = getChar()
                        if myC and caster and caster ~= myC and victim == myC then
                            local fuse = (type(fuseSec) == "number" and fuseSec > 0) and fuseSec or 0.5
                            local now = os.clock()
                            hotarubiStickUntil[caster] = now + fuse
                            if (now - (hotarubiStickDedupe[caster] or 0)) >= 0.16 then
                                hotarubiStickDedupe[caster] = now
                                enqueueThreat({
                                    attacker = caster, hitAt = now + fuse, actionType = "Block",
                                    source = "Flame:HotarubiStick", priority = 4, hasGroundGeo = true,
                                    range = 80, aoe = true, requireFacing = false,
                                })
                            end
                        end
                    end)
                    hookModFn(hotarubiMod, "Snap", function(caster, token)
                        if caster and caster ~= getChar() then
                            local now = os.clock()
                            local stuck = hotarubiStickUntil[caster] and now <= (hotarubiStickUntil[caster] + 0.25)
                            local hrp = getHRP()
                            local aPos = getModelPosition(caster)
                            local dist = (hrp and aPos) and (hrp.Position - aPos).Magnitude or 999
                            if stuck or dist <= 42 then
                                hotarubiStickUntil[caster] = nil
                                enqueueThreat({
                                    attacker = caster, hitAt = now + 0.08, actionType = "Block",
                                    source = "Flame:HotarubiSnap", priority = 4, hasGroundGeo = true,
                                    range = 80, aoe = true, requireFacing = false,
                                })
                            end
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

                safePcall("SkillHooks", installSkillAndCritHooks)
                safePcall("MobBossHooks", installMobAndBossHooks)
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

        local function predictProjIntercept(proj, pPos, myPos, now, myVelXZ)
            myVelXZ = myVelXZ or Vector3.zero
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
                    local relSpd = math.max(10, spd - (d > 0.05 and myVelXZ:Dot(toMe.Unit) or 0))
                    local eta = math.max(0, (d - effL) / relSpd) + delayWait
                    local predMyPos = myPos + myVelXZ * math.clamp(eta, 0, 0.30)
                    local predToMe = predMyPos - pPos
                    local flatDir = Vector3.new(predToMe.X, 0, predToMe.Z)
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
            local relSpd = math.max(10, spd - myVelXZ:Dot(dir))
            local along0 = (myPos - pPos):Dot(dir)
            local estEta = math.clamp(math.max(0, (along0 - effL) / relSpd) + delayWait, 0, 0.30)
            local predMyPos = (myVelXZ.Magnitude > 1.5) and (myPos + myVelXZ * estEta) or myPos
            local toMe = predMyPos - pPos
            local along = toMe:Dot(dir)

            if not proj.onlyExplosion and along >= -2.5 and along <= (maxTravel + effL + 2.0) then
                local closest = pPos + dir * math.max(0, along)
                local diff = predMyPos - closest
                local perpXZ = Vector3.new(diff.X, 0, diff.Z).Magnitude
                local perpY = math.abs(diff.Y)
                if perpXZ <= (effW + latPad) and perpY <= (effH + 2.6) then
                    -- CRITICAL: Subtract effL (depth along flight axis), NOT effW (width)! Fixes Sea Quake 400ms early fire!
                    local eta = math.max(0, (along - effL) / relSpd) + delayWait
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
                local leadSec = math.clamp(((S.parry.leadMs or 38) / 1000) + (pingSec * 0.45), 0.030, 0.28)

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
                        local rawMyVel = hrp.AssemblyLinearVelocity
                        local myVelXZ = Vector3.new(rawMyVel.X, 0, rawMyVel.Z)
                        if myVelXZ.Magnitude > 120 then myVelXZ = Vector3.zero end
                        local inPath, eta, evadeDir, exitDist = predictProjIntercept(proj, pPos, hrp.Position, now, myVelXZ)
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
                                    impactAt = now + eta,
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
        safePcall("Projectiles", installProjectiles)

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
                                            drawBoxZone(center, lane.fwd, lane.range + 3.6, lane.width + 3.2, col, inL)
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

                            local gtViz = snapshotGroundTelegraph(model, 16)
                            if gtViz then
                                local kind = tostring(gtViz.kind or "Parryable")
                                local actType = classifyTelegraphKind(kind)
                                local col = getKindColor(kind, actType)
                                local inBox, evadeDir, _, _, exitDist = evalAttackHitbox(model, nil, gtViz.lowShape == "circle", gtViz.lowShape ~= "circle", nil, nil, nil, nil, gtViz)

                                local lowShape = gtViz.lowShape
                                local originPos = gtViz.originPos
                                local fwd = gtViz.fwd
                                local scalarOff = gtViz.scalarOff
                                local anchor = gtViz.anchor
                                local gtRange = gtViz.range
                                local gtWidth = gtViz.width
                                local gtArc = gtViz.arcDeg

                                if lowShape == "box" or lowShape == "rectangle" or lowShape == "line" then
                                    local boxCenter = (anchor ~= "mob" and anchor ~= "center") and (originPos + fwd * (gtRange * 0.5 + scalarOff)) or originPos
                                    drawBoxZone(boxCenter, fwd, gtRange + 3.6, gtWidth + 3.2, col, inBox)
                                elseif lowShape == "cone" or lowShape == "wedge" or lowShape == "arc" then
                                    drawConeZone(originPos + fwd * scalarOff, fwd, gtRange + 1.8, gtArc, col, inBox)
                                else
                                    drawCircleZone(originPos + fwd * scalarOff, gtRange + 1.8, col, inBox)
                                end
                                local remStr = (type(gtViz.activeUntil) == "number") and string.format("%.2fs", math.max(0, gtViz.activeUntil - srvNow)) or "-"
                                allocLabel(originPos + Vector3.new(0, 3.2, 0), string.format("%s [%s] %s | %s", gtViz.shape, kind, remStr, inBox and "IN" or "OUT"), col)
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
                                local lungeAdd = (S.parry.predictVelocity and predRem > 0.01 and isDash and rng < 16) and lunge or 0

                                if isAoe then
                                    drawCircleZone(aPos, rng * math.max(1, scale * 0.85) + 1.6 + (lungeAdd * 0.5), col, inBox)
                                else
                                    local reach = rng * math.max(1, scale * 0.88) + lungeAdd
                                    local backOverlap = 1.8 * scale
                                    local sidePad = (wid <= 5.0) and 1.0 or (isDash and 1.2 or 1.6)
                                    local boxW = wid * math.max(1, scale * 0.88) + sidePad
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
                        local rawMyVel = hrp.AssemblyLinearVelocity
                        local myVelXZ = Vector3.new(rawMyVel.X, 0, rawMyVel.Z)
                        if myVelXZ.Magnitude > 120 then myVelXZ = Vector3.zero end
                        local inPath, eta, evadeDir, exitDist = predictProjIntercept(proj, pPos, hrp.Position, now, myVelXZ)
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

