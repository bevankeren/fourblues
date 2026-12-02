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
            windowCoveredUntil = 0,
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

        local CAL_PATH = "BeverlyHub/FourBlues/parry_cal_v10.json"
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
                newFrac = math.clamp(newFrac, math.max(0.14, entry.hitFrac - 0.08), math.min(0.88, entry.hitFrac + 0.14))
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
                    ["127854907223516"] = { name = "Katana:Attack1", kind = "M1", hitFrac = 0.565, fallbackSec = 0.39, range = 9.8, width = 7.1, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["135412657447927"] = { name = "Katana:Attack2", kind = "M1", hitFrac = 0.620, fallbackSec = 0.41, range = 9.8, width = 7.1, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["93503495277569"] = { name = "Katana:Attack3", kind = "M1", hitFrac = 0.545, fallbackSec = 0.37, range = 9.8, width = 7.1, lunge = 1.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["77826698064342"] = { name = "Katana:Attack4", kind = "M1", hitFrac = 0.635, fallbackSec = 0.44, range = 10.5, width = 7.5, lunge = 2.2, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17421480880"] = { name = "Katana:CriticalAttack", kind = "Crit", hitFrac = 0.52, fallbackSec = 0.46, range = 14.5, width = 9.5, lunge = 5.0, contactRange = 7.5, dashSpeed = 70, isDashMove = true, aoe = true, action = "Block", isSkill = false, precision = true },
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
                    ["82101921523289"] = { name = "Three Sword:CriticalAttack", kind = "Crit", hitFrac = 0.52, fallbackSec = 0.46, range = 13.5, width = 8.4, lunge = 5.0, contactRange = 7.5, dashSpeed = 75, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["123516692336026"] = { name = "Three Sword:SprintAttack", kind = "Crit", hitFrac = 0.44, fallbackSec = 0.39, range = 14.0, width = 8.0, lunge = 6.0, contactRange = 7.5, dashSpeed = 85, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["115481481576087"] = { name = "Nodachi:Attack1", kind = "M1", hitFrac = 0.58, fallbackSec = 0.42, range = 11.4, width = 7.8, lunge = 2.0, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["85596644855260"] = { name = "Nodachi:Attack2", kind = "M1", hitFrac = 0.59, fallbackSec = 0.43, range = 11.4, width = 7.8, lunge = 2.0, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["97642928033946"] = { name = "Nodachi:Attack3", kind = "M1", hitFrac = 0.58, fallbackSec = 0.42, range = 11.4, width = 7.8, lunge = 2.0, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["88959629065473"] = { name = "Nodachi:Attack4", kind = "M1", hitFrac = 0.62, fallbackSec = 0.46, range = 12.2, width = 8.2, lunge = 2.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17489535041"] = { name = "Nodachi:CriticalAttack", kind = "Crit", hitFrac = 0.56, fallbackSec = 0.50, range = 15.0, width = 9.0, lunge = 5.0, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["140329810859097"] = { name = "Bisento:Attack1", kind = "M1", hitFrac = 0.58, fallbackSec = 0.42, range = 11.5, width = 7.8, lunge = 2.0, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["87024872996374"] = { name = "Bisento:Attack2", kind = "M1", hitFrac = 0.59, fallbackSec = 0.43, range = 11.5, width = 7.8, lunge = 2.0, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["129580198231315"] = { name = "Bisento:Attack3", kind = "M1", hitFrac = 0.58, fallbackSec = 0.42, range = 11.5, width = 7.8, lunge = 2.0, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["92415013257933"] = { name = "Bisento:Attack4", kind = "M1", hitFrac = 0.62, fallbackSec = 0.46, range = 12.2, width = 8.2, lunge = 2.6, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["129411465565813"] = { name = "Bisento:CriticalAttack", kind = "Crit", hitFrac = 0.56, fallbackSec = 0.50, range = 14.5, width = 9.0, lunge = 4.5, contactRange = 8.5, dashSpeed = 75, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["105260385862326"] = { name = "Bisento:SprintAttack", kind = "Crit", hitFrac = 0.46, fallbackSec = 0.42, range = 15.0, width = 7.0, lunge = 6.5, contactRange = 8.5, dashSpeed = 85, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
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
                    ["97899876637184"] = { name = "Black Leg:Attack4Air", kind = "M1", hitFrac = 0.44, fallbackSec = 0.35, range = 11.0, width = 7.2, lunge = 3.0, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["17464974947"] = { name = "Black Leg:CriticalAttack", kind = "Crit", hitFrac = 0.36, fallbackSec = 0.34, range = 13.5, width = 7.4, lunge = 5.5, contactRange = 7.0, dashSpeed = 75, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["103862437765188"] = { name = "Black Leg:SprintAttack", kind = "Crit", hitFrac = 0.38, fallbackSec = 0.34, range = 14.5, width = 7.4, lunge = 7.0, contactRange = 7.5, dashSpeed = 80, isDashMove = true, multiHits = 3, multiInterval = 0.19, multiIntervals = { 0.16, 0.367 }, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["117759319045682"] = { name = "Black Leg:SprintAttackAir", kind = "Crit", hitFrac = 0.38, fallbackSec = 0.34, range = 14.0, width = 7.6, lunge = 6.5, contactRange = 7.5, dashSpeed = 80, isDashMove = true, aoe = false, action = "Block", isSkill = false, precision = true },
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
                    ["117635798375817"] = { name = "Fist:Attack1", kind = "M1", hitFrac = 0.38, fallbackSec = 0.33, range = 8.8, width = 6.4, lunge = 1.5, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["93715070604862"] = { name = "Fist:Attack2", kind = "M1", hitFrac = 0.39, fallbackSec = 0.33, range = 8.8, width = 6.4, lunge = 1.5, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["114975584790284"] = { name = "Fist:Attack3", kind = "M1", hitFrac = 0.40, fallbackSec = 0.33, range = 8.8, width = 6.4, lunge = 1.5, aoe = false, action = "Block", isSkill = false, precision = true },
                    ["103283233578171"] = { name = "Fist:Attack4", kind = "M1", hitFrac = 0.43, fallbackSec = 0.35, range = 9.4, width = 6.8, lunge = 2.0, aoe = false, action = "Block", isSkill = false, precision = true },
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
                    ["123024904142806"] = { name = "1SS:36 Pound Phoenix", kind = "Skill", hitFrac = 0.52, fallbackSec = 0.46, range = 40.0, width = 10.8, lunge = 3.0, projVel = 150, multiHits = 3, multiInterval = 0.15, aoe = false, action = "Block", isSkill = true, isProjCast = true, precision = true },
                    ["112696268381822"] = { name = "1SS:Bird Dance", kind = "Skill", hitFrac = 0.49, fallbackSec = 0.42, range = 19.0, width = 10.0, lunge = 13.0, contactRange = 8.5, dashSpeed = 90, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["126137788013186"] = { name = "1SS:Flying Dragon Blaze", kind = "Skill", hitFrac = 0.48, fallbackSec = 0.46, range = 18.0, width = 8.8, lunge = 6.0, projVel = 150, isChargeSkill = true, chargeReleaseDelay = 0.12, deferToProjWhenCharged = true, aoe = false, action = "Block", isSkill = true, isProjCast = true, precision = true },
                    ["79608482598047"] = { name = "1SS:Lion Song", kind = "Skill", hitFrac = 0.24, fallbackSec = 0.46, range = 42.0, width = 7.2, lunge = 22.0, contactRange = 8.0, dashSpeed = 160, isDashMove = true, isChargeSkill = true, chargeReleaseDelay = 0.12, multiHits = 1, multiInterval = 0, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["115007418008557"] = { name = "1SS:Lion Song Finisher", kind = "Skill", hitFrac = 0.28, fallbackSec = 0.46, range = 42.0, width = 7.2, lunge = 22.0, contactRange = 8.0, dashSpeed = 160, isDashMove = true, isChargeSkill = true, chargeReleaseDelay = 0.12, multiHits = 1, multiInterval = 0, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["132149039350688"] = { name = "2SS:Mixed Bumaki", kind = "Skill", hitFrac = 0.48, fallbackSec = 0.55, range = 16.0, width = 12.0, lunge = 3.0, projVel = 25, aoe = true, action = "Dodge", isSkill = true, isProjCast = true, precision = true },
                    ["94393743749422"] = { name = "2SS:Paradise Totsuka", kind = "Skill", hitFrac = 0.56, fallbackSec = 0.48, range = 28.0, width = 9.5, lunge = 14.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["77697259534644"] = { name = "2SS:Paradise Waterfall", kind = "Skill", hitFrac = 0.45, fallbackSec = 0.42, range = 26.0, width = 9.5, lunge = 14.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["122712660556974"] = { name = "2SS:Paradise Waterfall ParryDash", kind = "Skill", hitFrac = 0.34, fallbackSec = 0.28, range = 26.0, width = 9.5, lunge = 14.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["101642749377462"] = { name = "2SS:Shimi Daikon", kind = "Skill", hitFrac = 0.40, fallbackSec = 0.34, range = 17.5, width = 10.5, lunge = 5.5, projVel = 100, aoe = false, action = "Block", isSkill = true, isProjCast = true, precision = true },
                    ["106628875534410"] = { name = "3SS:Atonement 1", kind = "Skill", hitFrac = 0.26, fallbackSec = 0.28, range = 11.5, width = 10.0, lunge = 4.0, contactRange = 7.5, dashSpeed = 65, isDashMove = true, multiHits = 3, multiInterval = 0.18, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["107119971857410"] = { name = "3SS:Atonement 2", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.36, range = 11.5, width = 10.0, lunge = 3.0, isDashMove = false, multiHits = 1, multiInterval = 0, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["127170936799349"] = { name = "3SS:Atonement Full", kind = "Skill", hitFrac = 0.22, fallbackSec = 0.26, range = 12.0, width = 10.5, lunge = 4.5, contactRange = 7.5, dashSpeed = 65, isDashMove = true, multiHits = 4, multiInterval = 0.20, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["130171326921408"] = { name = "3SS:Hell Splitter", kind = "Skill", hitFrac = 0.32, fallbackSec = 0.36, range = 32.0, width = 7.4, lunge = 20.0, contactRange = 8.0, dashSpeed = 150, isDashMove = true, isChargeSkill = true, chargeReleaseDelay = 0.12, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["80850379792202"] = { name = "3SS:One Thousand Worlds 1", kind = "Skill", hitFrac = 0.55, fallbackSec = 0.55, range = 34.0, width = 7.8, lunge = 22.0, contactRange = 8.0, dashSpeed = 155, isDashMove = true, isChargeSkill = true, chargeReleaseDelay = 0.12, multiHits = 1, multiInterval = 0, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["104515021928159"] = { name = "3SS:One Thousand Worlds 2", kind = "Skill", hitFrac = 0.24, fallbackSec = 0.22, range = 34.0, width = 7.8, lunge = 22.0, contactRange = 8.0, dashSpeed = 155, isDashMove = true, multiHits = 1, multiInterval = 0, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["120102473741129"] = { name = "3SS:One Thousand Worlds Midair", kind = "Skill", hitFrac = 0.30, fallbackSec = 0.30, range = 32.0, width = 8.0, lunge = 20.0, contactRange = 8.0, dashSpeed = 150, isDashMove = true, isChargeSkill = true, chargeReleaseDelay = 0.12, multiHits = 1, multiInterval = 0, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["114177138218153"] = { name = "3SS:Purgatory Six Paths", kind = "Skill", hitFrac = 0.52, fallbackSec = 0.58, range = 30.0, width = 9.5, lunge = 14.0, contactRange = 9.0, dashSpeed = 120, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["88942012466227"] = { name = "Spearwing:Nimbus", kind = "Skill", hitFrac = 0.34, fallbackSec = 0.30, range = 11.8, width = 10.5, lunge = 3.5, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["131707483646967"] = { name = "Spearwing:DashNimbus", kind = "Skill", hitFrac = 0.36, fallbackSec = 0.32, range = 19.5, width = 8.2, lunge = 11.0, contactRange = 8.5, dashSpeed = 85, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["88898175327004"] = { name = "Spearwing:Jetstream", kind = "Skill", hitFrac = 0.36, fallbackSec = 0.34, range = 26.0, width = 7.4, lunge = 15.0, contactRange = 8.5, dashSpeed = 100, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["119546248065692"] = { name = "Spearwing:JetstreamAir", kind = "Skill", hitFrac = 0.34, fallbackSec = 0.32, range = 34.0, width = 8.0, lunge = 16.0, contactRange = 9.0, dashSpeed = 100, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["91975083640059"] = { name = "Spearwing:Whirlwind1", kind = "Skill", hitFrac = 0.32, fallbackSec = 0.28, range = 12.5, width = 11.5, lunge = 3.5, multiHits = 1, multiInterval = 0, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["100841796078299"] = { name = "Spearwing:Whirlwind2", kind = "Skill", hitFrac = 0.26, fallbackSec = 0.26, range = 13.0, width = 12.0, lunge = 4.0, multiHits = 2, multiInterval = 0.16, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["111123460110530"] = { name = "Spearwing:Whirlwind3", kind = "Skill", hitFrac = 0.22, fallbackSec = 0.24, range = 13.5, width = 12.5, lunge = 4.5, multiHits = 3, multiInterval = 0.15, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["103638251311226"] = { name = "Spearwing:Whirlwind4", kind = "Skill", hitFrac = 0.20, fallbackSec = 0.24, range = 14.0, width = 13.0, lunge = 5.5, multiHits = 4, multiInterval = 0.14, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["112636302413314"] = { name = "Spearwing:WhirlwindAir1", kind = "Skill", hitFrac = 0.34, fallbackSec = 0.28, range = 15.0, width = 14.0, lunge = 6.0, contactRange = 9.0, dashSpeed = 75, isDashMove = true, multiHits = 1, multiInterval = 0, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["134862620945090"] = { name = "Spearwing:WhirlwindAir2", kind = "Skill", hitFrac = 0.26, fallbackSec = 0.26, range = 15.5, width = 14.5, lunge = 6.5, contactRange = 9.0, dashSpeed = 75, isDashMove = true, multiHits = 2, multiInterval = 0.12, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["83443038671839"] = { name = "Spearwing:WhirlwindAir3", kind = "Skill", hitFrac = 0.22, fallbackSec = 0.25, range = 16.0, width = 14.5, lunge = 7.5, contactRange = 9.0, dashSpeed = 75, isDashMove = true, multiHits = 3, multiInterval = 0.12, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["111281382539755"] = { name = "Spearwing:WhirlwindAir4", kind = "Skill", hitFrac = 0.20, fallbackSec = 0.24, range = 16.5, width = 15.0, lunge = 8.5, contactRange = 9.0, dashSpeed = 75, isDashMove = true, multiHits = 4, multiInterval = 0.12, aoe = true, action = "Block", isSkill = true, precision = true },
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
                    ["88869435737457"] = { name = "Black Leg:Party Table", kind = "Skill", hitFrac = 0.165, fallbackSec = 0.18, range = 9.8, width = 9.8, lunge = 1.5, aoe = true, action = "Block", isSkill = true, multiHits = 9, multiInterval = 0.115, precision = true },
                    ["135810366723066"] = { name = "Black Leg:Party Table Air", kind = "Skill", hitFrac = 0.165, fallbackSec = 0.18, range = 13.0, width = 7.4, lunge = 3.0, contactRange = 8.0, isDashMove = true, aoe = false, action = "Block", isSkill = true, multiHits = 5, multiInterval = 0.115, precision = true },
                    ["94642790430025"] = { name = "Black Leg:Collier", kind = "Skill", hitFrac = 0.22, fallbackSec = 0.24, range = 17.5, width = 6.8, lunge = 10.0, contactRange = 7.5, dashSpeed = 85, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["100585030076586"] = { name = "Black Leg:Collier Air", kind = "Skill", hitFrac = 0.24, fallbackSec = 0.26, range = 16.5, width = 10.0, lunge = 8.0, contactRange = 8.5, dashSpeed = 80, isDashMove = true, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["85843662534443"] = { name = "Black Leg:Diable Jambe", kind = "Skill", hitFrac = 0.18, fallbackSec = 0.20, range = 9.5, width = 9.5, lunge = 2.0, aoe = true, action = "Block", isSkill = true, multiHits = 5, multiInterval = 0.14, precision = true },
                    ["115345059888940"] = { name = "Black Leg:Spectre", kind = "Skill", hitFrac = 0.16, fallbackSec = 0.18, range = 13.5, width = 7.8, lunge = 3.0, contactRange = 8.5, isDashMove = true, aoe = false, action = "Block", isSkill = true, multiHits = 7, multiInterval = 0.143, precision = true },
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
                    ["130573545447950"] = { name = "Flame:Rocket Punch", kind = "Skill", hitFrac = 0.40, fallbackSec = 0.35, range = 16.0, width = 5.8, lunge = 12.0, contactRange = 6.5, dashSpeed = 95, isDashMove = true, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["88016865476685"] = { name = "Flame:Charged Fire Fist", kind = "Skill", hitFrac = 0.45, fallbackSec = 0.42, range = 55.0, width = 6.8, lunge = 2.0, projVel = 220, isChargeSkill = true, chargeReleaseDelay = 0.08, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["108668474428096"] = { name = "Flame:Meteor Fist", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.40, range = 28.0, width = 6.8, lunge = 12.0, projVel = 220, contactRange = 7.5, dashSpeed = 100, isDashMove = true, isChargeSkill = true, chargeReleaseDelay = 0.08, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["89310661924607"] = { name = "Flame:Flame Higan", kind = "Skill", hitFrac = 0.32, fallbackSec = 0.35, range = 20.0, width = 4.6, lunge = 1.5, projVel = 140, isChargeSkill = true, multiHits = 6, multiInterval = 0.12, aoe = false, action = "Block", isSkill = true, isProjCast = true, precision = true },
                    ["74079901145978"] = { name = "Flame:Hibashira", kind = "Skill", hitFrac = 0.38, fallbackSec = 0.35, range = 14.5, width = 10.0, lunge = 0.0, multiHits = 1, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["110001902137208"] = { name = "Flame:Jujika", kind = "Skill", hitFrac = 0.42, fallbackSec = 0.35, range = 11.0, width = 8.0, lunge = 3.0, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["127534823530383"] = { name = "Flame:Enjomo", kind = "Skill", hitFrac = 0.44, fallbackSec = 0.35, range = 14.5, width = 14.5, lunge = 0, isChargeSkill = true, chargeReleaseDelay = 0.25, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["132440292280976"] = { name = "Flame:Hotarubi", kind = "Skill", hitFrac = 0.48, fallbackSec = 0.52, range = 28.0, width = 14.0, lunge = 0, isChargeSkill = true, chargeReleaseDelay = 0.22, multiHits = 1, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["74873080977732"] = { name = "Flame:Hidaruma", kind = "Skill", hitFrac = 0.38, fallbackSec = 0.30, range = 40.0, width = 40.0, lunge = 0, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["113740938407349"] = { name = "Flame:Entei", kind = "Skill", hitFrac = 0.52, fallbackSec = 0.55, range = 40.0, width = 24.0, lunge = 0, projVel = 80, isChargeSkill = true, chargeReleaseDelay = 0.22, aoe = true, action = "Dodge", forceDodge = true, isSkill = true, precision = true },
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
                    ["83451173492212"] = { name = "Tremor:Gekishin", kind = "Skill", hitFrac = 0.72, fallbackSec = 0.35, range = 16.0, width = 6.5, lunge = 10.0, isDashMove = true, dashSpeed = 90, contactRange = 10.0, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["120770746557509"] = { name = "Tremor:Kaishin", kind = "Skill", hitFrac = 0.48, fallbackSec = 0.38, range = 44.5, width = 16.5, lunge = 2.0, isChargeSkill = true, chargeReleaseDelay = 0.14, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["71072311741428"] = { name = "Tremor:Quake Hammer", kind = "Skill", hitFrac = 0.45, fallbackSec = 0.30, range = 28.0, width = 9.0, lunge = 0, isDashMove = true, dashSpeed = 90, dashMaxDur = 0.45, contactRange = 10.5, aoe = false, action = "Block", isSkill = true, precision = true },
                    ["75219409330122"] = { name = "Tremor:Helmet Splitter Grab", kind = "Skill", hitFrac = 0.73, fallbackSec = 0.417, range = 14.0, width = 8.0, lunge = 8.0, isDashMove = true, dashSpeed = 55, dashMaxDur = 0.40, contactRange = 11.0, aoe = false, action = "Dodge", forceDodge = true, isSkill = true, precision = true },
                    ["128949317121783"] = { name = "Tremor:Kabutowari Smash", kind = "Skill", hitFrac = 0.64, fallbackSec = 0.35, range = 11.0, width = 11.0, lunge = 2.0, aoe = true, action = "Dodge", forceDodge = true, isSkill = true, precision = true },
                    ["108209145685767"] = { name = "Tremor:Tremor Wave", kind = "Skill", hitFrac = 0.70, fallbackSec = 0.35, range = 12.0, width = 12.0, lunge = 0, aoe = true, action = "Block", isSkill = true, precision = true },
                    ["84882108242262"] = { name = "Tremor:Sea Quake", kind = "Skill", hitFrac = 0.86, fallbackSec = 1.05, range = 60.0, width = 60.0, lunge = 0, isChargeSkill = true, chargeReleaseDelay = 0.12, aoe = true, action = "Dodge", forceDodge = true, isSkill = true, precision = true },
                    ["82596115744180"] = { name = "Tremor:Shima Yurashi", kind = "Skill", hitFrac = 0.48, fallbackSec = 0.40, range = 24.0, width = 24.0, lunge = 0, isChargeSkill = true, chargeReleaseDelay = 0.12, aoe = true, action = "Dodge", forceDodge = true, isSkill = true, precision = true },
                    ["102674284735105"] = { name = "Tremor:Shake the World", kind = "Skill", hitFrac = 0.66, fallbackSec = 0.40, range = 22.0, width = 22.0, lunge = 0, isChargeSkill = true, chargeReleaseDelay = 0.15, aoe = true, action = "Dodge", forceDodge = true, isSkill = true, precision = true },
                    ["105711557311288"] = { name = "Tremor:Bedrock Burst", kind = "Skill", hitFrac = 0.36, fallbackSec = 0.24, range = 12.0, width = 12.0, lunge = 0, aoe = true, action = "Dodge", forceDodge = true, isSkill = true, precision = true },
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
                    ["78872302452016"] = { name = "Arlong:Kiribachi Frenzy", kind = "Skill", hitFrac = 0.295, fallbackSec = 1.48, range = 16.5, width = 11.0, lunge = 4.0, isDashMove = false, aoe = false, action = "Block", isSkill = true, multiHits = 4, multiInterval = 0.24, precision = true },
                    ["138633370615308"] = { name = "Arlong:Kiribachi Wave", kind = "Skill", hitFrac = 0.43, fallbackSec = 1.98, range = 24.0, width = 16.0, lunge = 2.5, aoe = true, action = "Block", isSkill = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["126018919195330"] = { name = "Arlong:Shark Tooth Drill", kind = "Skill", hitFrac = 0.25, fallbackSec = 0.85, range = 36.0, width = 8.0, lunge = 0, isDashMove = true, dashSpeed = 68, dashMaxDur = 1.05, contactRange = 13.0, aoe = false, action = "Dodge", forceDodge = true, isSkill = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["125961110491369"] = { name = "Arlong:Shoryo no Mizu", kind = "Skill", hitFrac = 0.535, fallbackSec = 0.91, range = 28.0, width = 9.5, lunge = 2.0, projVel = 120, aoe = false, action = "Block", isSkill = true, isProjCast = true, multiHits = 1, multiInterval = 0, precision = true },
                    ["133946383918156"] = { name = "Arlong:Tooth Gum", kind = "Skill", hitFrac = 0.43, fallbackSec = 0.66, range = 15.0, width = 8.0, lunge = 5.5, isDashMove = false, aoe = false, action = "Block", isSkill = true, multiHits = 1, multiInterval = 0, precision = true },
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

