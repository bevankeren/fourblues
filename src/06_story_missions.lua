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

