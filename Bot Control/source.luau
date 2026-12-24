--[[
MIT License

Copyright (c) 2026 E God/Fred
]]

-- code.lua | BotControl v10 (Lua / Roblox Executor / FE-Compliant)
--[[
╔══════════════════════════════════════════════════════════════════╗
║                  BOT CONTROL v10 - Servant Script                ║
║  FE-Compliant | Stealth Hardened | Multi-Bot | Multi-Master      ║
╠══════════════════════════════════════════════════════════════════╣
║  CONFIG (via getgenv() before executing, or defaults below):     ║
║    MASTER_NAMES = {"YourUsername"}   (table or comma string)     ║
║    PREFIX       = "!"                                            ║
║    BOT_INDEX    = 1                                              ║
║    MAX_BOTS     = 1                                              ║
║    STEALTH_MODE = false   (true = suppress chat feedback)        ║
║    ANNOUNCE_LOAD= false   (true = announce in public chat)       ║
║    ENABLE_GUI   = false   (true = open local control bar)        ║
╚══════════════════════════════════════════════════════════════════╝
]]

-- ══════════════════════════════════════════════════════════════════
--  ENVIRONMENT & RE-EXECUTION CLEANUP
-- ══════════════════════════════════════════════════════════════════
local env = (getgenv and getgenv()) or shared or _G

if type(env.__BOT_CTRL_CLEANUP) == "function" then
    pcall(env.__BOT_CTRL_CLEANUP)
end

-- ══════════════════════════════════════════════════════════════════
--  CAPABILITY DETECTION & STEALTH SERVICE WRAPPER
-- ══════════════════════════════════════════════════════════════════
local function probeFn(fn)
    return type(fn) == "function" and fn or nil
end

local fnCloneRef    = probeFn(cloneref)
local fnSetSimRad   = probeFn(setsimulationradius)
local fnSetHidden   = probeFn(sethiddenproperty)
local fnGetConns    = probeFn(getconnections)
local fnGetHui      = probeFn(gethui)
local fnHookMeta    = probeFn(hookmetamethod)
local fnNewCClosure = probeFn(newcclosure)
local fnCheckCaller = probeFn(checkcaller)
local fnHttpGet     = probeFn(function(url) return game:HttpGet(url) end)

local function getService(name)
    local ok, svc = pcall(game.GetService, game, name)
    if not ok or not svc then return nil end
    if fnCloneRef then
        local ok2, cloned = pcall(fnCloneRef, svc)
        if ok2 and cloned then return cloned end
    end
    return svc
end

local Players           = getService("Players")
local RunService        = getService("RunService")
local TeleportService   = getService("TeleportService")
local HttpService       = getService("HttpService")
local VirtualUser       = getService("VirtualUser")
local ReplicatedStorage = getService("ReplicatedStorage")
local TextChatService   = getService("TextChatService")
local UserInputService  = getService("UserInputService")
local StarterGui        = getService("StarterGui")
local Lighting          = getService("Lighting")
local CoreGui           = getService("CoreGui")

local LP = Players.LocalPlayer
while not LP do
    Players.PlayerAdded:Wait()
    LP = Players.LocalPlayer
end

-- ══════════════════════════════════════════════════════════════════
--  CONFIGURATION NORMALIZATION
-- ══════════════════════════════════════════════════════════════════
local function parseMasterList(raw)
    local list = {}
    if type(raw) == "table" then
        for _, v in ipairs(raw) do
            if type(v) == "string" and v:match("%S") then
                table.insert(list, v:match("^%s*(.-)%s*$"))
            end
        end
    elseif type(raw) == "string" then
        for tok in raw:gmatch("[^,]+") do
            local trimmed = tok:match("^%s*(.-)%s*$")
            if trimmed ~= "" then table.insert(list, trimmed) end
        end
    end
    if #list == 0 then
        table.insert(list, LP.Name)
    end
    return list
end

local MASTER_NAMES  = parseMasterList(env.MASTER_NAMES)
local PREFIX        = (type(env.PREFIX) == "string" and #env.PREFIX > 0) and env.PREFIX or "!"
local BOT_INDEX     = math.max(1, math.floor(tonumber(env.BOT_INDEX) or 1))
local MAX_BOTS      = math.max(1, math.floor(tonumber(env.MAX_BOTS) or 1))
local STEALTH_MODE  = true
local ANNOUNCE_LOAD = true
local ENABLE_GUI    = false

local MAX_FLING     = 16384
local NL            = "\226\128\168"
local BURST_SIZE    = 3
local BURST_GAP     = 2.6
local MSG_SPACING   = 0.22
local DEFAULT_WS    = 16
local DEFAULT_JH    = 7.2
local DEFAULT_GRAV  = workspace.Gravity

-- ══════════════════════════════════════════════════════════════════
--  STATE & CONNECTION REGISTRY
-- ══════════════════════════════════════════════════════════════════
local unloaded        = false
local connections     = {}
local loopId          = {}
local activeLoops     = {}
local loopMeta        = {}
local userLoopId      = {}
local userLoopCount   = 0
local savedPositions  = {}
local checkpointCF    = nil
local chatQueue       = {}
local queueGen        = 0
local processingChat  = false
local whitelist       = {}
local blacklist       = {}
local recentChatDedup = {}
local currentSender   = nil
local flingDepth      = 0
local noclipSaved     = {}
local spoofEnabled    = false
local spoofHooked     = false
local origFallenY     = workspace.FallenPartsDestroyHeight
local guiRoot         = nil

local BOT_PHASE       = 0
local BOT_FOLLOW_DIST = 4
local BOT_STALK_DIST  = 4

local function recalcBotOffsets()
    BOT_PHASE      = (BOT_INDEX - 1) * (2 * math.pi / math.max(MAX_BOTS, 1))
    BOT_STALK_DIST = 4 + (BOT_INDEX - 1) * 2
end
recalcBotOffsets()

local function botFollowOffset(dist)
    dist = dist or BOT_FOLLOW_DIST
    return CFrame.new(math.cos(BOT_PHASE) * dist, 0, math.sin(BOT_PHASE) * dist)
end

local function trackConn(conn)
    if conn then table.insert(connections, conn) end
    return conn
end

local function notifyLocal(title, text)
    pcall(function()
        StarterGui:SetCore("SendNotification", {
            Title = title,
            Text = text,
            Duration = 4,
        })
    end)
end

-- ══════════════════════════════════════════════════════════════════
--  STEALTH METATABLE PROPERTY SPOOFER & ANTI-AFK
-- ══════════════════════════════════════════════════════════════════
local function getCharacter()
    return LP and LP.Character
end

local function getRoot(player)
    local char = player and player.Character
    return char and (char:FindFirstChild("HumanoidRootPart") or char.PrimaryPart)
end

local function getHumanoid(player)
    local char = player and player.Character
    return char and char:FindFirstChildOfClass("Humanoid")
end

local function setupPropertySpoof()
    if spoofHooked or not fnHookMeta or not fnNewCClosure or not fnCheckCaller then return end
    local ok = pcall(function()
        local oldIndex
        oldIndex = fnHookMeta(game, "__index", fnNewCClosure(function(self, key)
            if not unloaded and spoofEnabled and not fnCheckCaller() then
                local char = LP.Character
                if char and typeof(self) == "Instance" and self:IsA("Humanoid") and self:IsDescendantOf(char) then
                    if key == "WalkSpeed" then return DEFAULT_WS end
                    if key == "JumpHeight" then return DEFAULT_JH end
                    if key == "JumpPower" then return 50 end
                end
            end
            return oldIndex(self, key)
        end))
        spoofHooked = true
    end)
    if not ok then spoofHooked = false end
end
setupPropertySpoof()

-- Anti-AFK: disable existing Idled connections if executor supports getconnections, plus clean fallback
if fnGetConns then
    pcall(function()
        for _, conn in ipairs(fnGetConns(LP.Idled)) do
            if conn.Disable then conn:Disable()
            elseif conn.Disconnect then conn:Disconnect() end
        end
    end)
end
trackConn(LP.Idled:Connect(function()
    if unloaded then return end
    pcall(function()
        VirtualUser:CaptureController()
        VirtualUser:ClickButton2(Vector2.new())
    end)
end))

pcall(function()
    if fnSetSimRad then
        fnSetSimRad(1000)
    elseif fnSetHidden then
        fnSetHidden(LP, "SimulationRadius", 1000)
    end
end)

-- ══════════════════════════════════════════════════════════════════
--  PHYSICS REP ROOT REF CAPABILITY PROBE
-- ══════════════════════════════════════════════════════════════════
local CAN_PHYS_REP = false
local HAS_INST_HANDLE = (type(InstanceHandle) == "table" or type(InstanceHandle) == "userdata") and type(InstanceHandle.new) == "function"
if fnSetHidden then
    local testRoot = getRoot(LP)
    if testRoot then
        CAN_PHYS_REP = pcall(function()
            if HAS_INST_HANDLE then
                fnSetHidden(testRoot, "PhysicsRepRootRef", InstanceHandle.new(testRoot))
                fnSetHidden(testRoot, "PhysicsRepRootRef", InstanceHandle.new(nil))
            else
                fnSetHidden(testRoot, "PhysicsRepRootRef", testRoot)
                fnSetHidden(testRoot, "PhysicsRepRootRef", nil)
            end
        end)
    end
end

local function bindPhysRep(botRoot, targetRoot)
    if not CAN_PHYS_REP or not botRoot or not targetRoot then return end
    pcall(fnSetHidden, botRoot, "PhysicsRepRootRef", HAS_INST_HANDLE and InstanceHandle.new(targetRoot) or targetRoot)
end

local function clearPhysRep(botRoot)
    if not CAN_PHYS_REP or not botRoot then return end
    pcall(fnSetHidden, botRoot, "PhysicsRepRootRef", HAS_INST_HANDLE and InstanceHandle.new(nil) or nil)
end

-- ══════════════════════════════════════════════════════════════════
--  UNIFIED LOOP ENGINE
-- ══════════════════════════════════════════════════════════════════
local function stopLoop(name)
    loopId[name] = (loopId[name] or 0) + 1
    activeLoops[name] = nil
    local meta = loopMeta[name]
    if meta and meta.onStop then
        pcall(meta.onStop)
    end
    loopMeta[name] = nil
end

local function isLoopActive(name)
    return activeLoops[name] ~= nil
end

-- category: "movement" | "combat" | "defense" | "chat" | "utility"
local function startLoop(name, fn, opts)
    opts = opts or {}
    stopLoop(name)
    local id = (loopId[name] or 0) + 1
    loopId[name] = id
    activeLoops[name] = id
    loopMeta[name] = {
        category = opts.category or "movement",
        charBound = opts.charBound ~= false,
        onStop = opts.onStop,
    }
    local stepEvent = opts.event or RunService.Heartbeat
    local interval = opts.interval

    task.spawn(function()
        while not unloaded and activeLoops[name] == id do
            if opts.physTarget then
                local tRoot = opts.physTarget()
                local myRoot = getRoot(LP)
                if myRoot and tRoot then bindPhysRep(myRoot, tRoot) end
            end
            local ok, err = pcall(fn)
            if not ok then
                stopLoop(name)
                break
            end
            if interval then
                task.wait(interval)
            else
                stepEvent:Wait()
            end
        end
        if activeLoops[name] == id then
            activeLoops[name] = nil
        end
        if opts.physTarget then
            clearPhysRep(getRoot(LP))
        end
    end)
end

local function stopCategory(cat)
    local toStop = {}
    for name, meta in pairs(loopMeta) do
        if meta.category == cat then
            table.insert(toStop, name)
        end
    end
    for _, name in ipairs(toStop) do
        stopLoop(name)
    end
end

local function stopAllLoops(includeUtility)
    local toStop = {}
    for name, meta in pairs(loopMeta) do
        if includeUtility or meta.category ~= "utility" then
            table.insert(toStop, name)
        end
    end
    for _, name in ipairs(toStop) do
        stopLoop(name)
    end
    local hum = getHumanoid(LP)
    local root = getRoot(LP)
    if hum and root then
        hum:MoveTo(root.Position)
    end
end

-- ══════════════════════════════════════════════════════════════════
--  CHAT RATE LIMITER & OUTPUT
-- ══════════════════════════════════════════════════════════════════
local function rawSendChat(message)
    if unloaded or type(message) ~= "string" or message == "" then return end
    message = message:sub(1, 200)

    local events = ReplicatedStorage and ReplicatedStorage:FindFirstChild("DefaultChatSystemChatEvents")
    if events then
        local sayMsg = events:FindFirstChild("SayMessageRequest")
        if sayMsg then
            pcall(sayMsg.FireServer, sayMsg, message, "All")
            return
        end
    end

    if TextChatService then
        local channels = TextChatService:FindFirstChild("TextChannels")
        if channels then
            local gen = channels:FindFirstChild("RBXGeneral") or channels:FindFirstChildOfClass("TextChannel")
            if gen then
                pcall(gen.SendAsync, gen, message)
                return
            end
        end
    end
end

local function queueChat(message, bypassStealth)
    if unloaded or (STEALTH_MODE and not bypassStealth) then return end
    if type(message) ~= "string" or message == "" then return end
    table.insert(chatQueue, message)
    if processingChat then return end

    processingChat = true
    local myGen = queueGen
    task.spawn(function()
        while not unloaded and queueGen == myGen and #chatQueue > 0 do
            for i = 1, BURST_SIZE do
                if unloaded or queueGen ~= myGen or #chatQueue == 0 then break end
                local msg = table.remove(chatQueue, 1)
                rawSendChat(msg)
                if i < BURST_SIZE and #chatQueue > 0 then
                    task.wait(MSG_SPACING + math.random() * 0.12)
                end
            end
            if #chatQueue > 0 then
                task.wait(BURST_GAP + math.random() * 0.35)
            end
        end
        processingChat = false
    end)
end

local function fireChat(message, bypassStealth)
    queueChat(message, bypassStealth)
end

local function clearChatQueue()
    queueGen = queueGen + 1
    chatQueue = {}
    processingChat = false
end

-- ══════════════════════════════════════════════════════════════════
--  CHAT FILTER BYPASS (WORD-BOUNDARY SAFE)
-- ══════════════════════════════════════════════════════════════════
local BYPASS_MAP = {
    {"bulge","bump"},{"horny","hungry"},{"bitch","witch"},{"bitches","witches"},
    {"porn","content"},{"sex","fun"},{"sexy","funky"},{"naked","anti clothes"},
    {"nude","natural"},{"boobs","bumps"},{"boob","bump"},{"tits","bumps"},
    {"ass","bum"},{"pussy","kitty"},{"dick","rod"},{"cock","rooster"},
    {"cum","water"},{"spank","bop"},{"slut","simp"},{"hoe","pal"},
    {"whore","worker"},{"nipple","nub"},{"erect","standing"},{"orgasm","rush"},
    {"masturbat","relax"},{"penis","rod"},{"vagina","area"},
    {"rape","grab"},{"raping","grabbing"},{"raped","grabbed"},
    {"fat","large"},{"hawk","blox"},{"spit","blox"},{"tuah","tua"},
    {"thang","thing"},{"slave","servant"},
}

local function bypassFilter(text)
    local result = text
    for _, pair in ipairs(BYPASS_MAP) do
        local orig, repl = pair[1], pair[2]
        local patLower = "%f[%a]" .. orig .. "%f[%A]"
        local patUpper = "%f[%a]" .. orig:upper() .. "%f[%A]"
        local origTitle = orig:sub(1, 1):upper() .. orig:sub(2)
        local replTitle = repl:sub(1, 1):upper() .. repl:sub(2)
        local patTitle = "%f[%a]" .. origTitle .. "%f[%A]"
        result = result:gsub(patLower, repl)
        result = result:gsub(patUpper, repl:upper())
        result = result:gsub(patTitle, replTitle)
    end
    return result
end

-- ══════════════════════════════════════════════════════════════════
--  UTILITIES & PLAYER RESOLUTION
-- ══════════════════════════════════════════════════════════════════
local function isMaster(player)
    if not player then return false end
    local pName = player.Name:lower()
    for _, name in ipairs(MASTER_NAMES) do
        if pName == name:lower() then return true end
    end
    return false
end

local function isWhitelisted(player)
    if not player then return false end
    return whitelist[player.UserId] == true or isMaster(player)
end

local function getMaster()
    for _, name in ipairs(MASTER_NAMES) do
        for _, p in ipairs(Players:GetPlayers()) do
            if p.Name:lower() == name:lower() then return p end
        end
    end
    return nil
end

local function findPlayer(query)
    if not query or query == "" then return nil end
    local q = query:lower()
    if q == "me" then return currentSender end
    if q == "random" or q == "rand" then
        local pool = {}
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LP then table.insert(pool, p) end
        end
        return #pool > 0 and pool[math.random(#pool)] or nil
    end
    if q == "nearest" or q == "closest" then
        local myRoot = getRoot(LP)
        if not myRoot then return nil end
        local best, bestD = nil, math.huge
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LP then
                local r = getRoot(p)
                if r then
                    local d = (myRoot.Position - r.Position).Magnitude
                    if d < bestD then bestD = d best = p end
                end
            end
        end
        return best
    end
    if q == "farthest" then
        local myRoot = getRoot(LP)
        if not myRoot then return nil end
        local best, bestD = nil, -1
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LP then
                local r = getRoot(p)
                if r then
                    local d = (myRoot.Position - r.Position).Magnitude
                    if d > bestD then bestD = d best = p end
                end
            end
        end
        return best
    end

    for _, p in ipairs(Players:GetPlayers()) do
        if p.Name:lower() == q or p.DisplayName:lower() == q then return p end
    end
    local matches = {}
    for _, p in ipairs(Players:GetPlayers()) do
        if p.Name:lower():find(q, 1, true) or p.DisplayName:lower():find(q, 1, true) then
            table.insert(matches, p)
        end
    end
    if #matches == 1 then return matches[1] end
    return nil
end

-- Use findTarget for offensive/movement targeting so bot never targets itself
local function findTarget(query, allowWhitelisted)
    local p = findPlayer(query)
    if not p or p == LP then return nil end
    if allowWhitelisted == false and isWhitelisted(p) then return nil end
    return p
end

local function findGroundY(x, z)
    local rayParams = RaycastParams.new()
    if LP.Character then
        rayParams.FilterDescendantsInstances = {LP.Character}
        rayParams.FilterType = Enum.RaycastFilterType.Exclude
    end
    local result = workspace:Raycast(Vector3.new(x, 500, z), Vector3.new(0, -1000, 0), rayParams)
    return result and result.Position.Y or nil
end

local function safeFloorY(pos)
    local minY = (workspace.FallenPartsDestroyHeight or -500) + 18
    if pos.Y < minY then
        return Vector3.new(pos.X, minY, pos.Z)
    end
    return pos
end

local function flingVel(dir, power)
    power = math.min(power or MAX_FLING, MAX_FLING)
    local d = dir.Magnitude > 0 and dir.Unit or Vector3.new(0, 1, 0)
    return d * power
end

local fakemsgs = {
    "hello","hey","hi","what","umm","uhh","hmm","cool","wow","woah",
    "ok","okay","yes","no","nice","where","who","when","why","good","pro",
    "bro","wait","oh","bruh","whatever","scripting","developer","master",
    "hey you","you seem cool","hey wait","what are you doing","who are you",
    "hello world","hey everyone","woah wait","wait for me","i am coming",
    "i like it","i love roblox","hey there","hello there","what was that",
    "no way","omg hi","did you see that","keeping myself safe","hey guys",
    "what is this game","i found this game on my recommended","let him cook",
}

local function fakeLine(displaySender, message, prefix)
    prefix = prefix or fakemsgs[math.random(1, #fakemsgs)]
    fireChat(prefix .. NL .. displaySender .. ": " .. message)
end

-- ══════════════════════════════════════════════════════════════════
--  FE-COMPLIANT PHYSICS & FLING CORE (ZERO BODYMOVER INSTANCES)
-- ══════════════════════════════════════════════════════════════════
local function restoreHumanoidState(hum)
    if not hum then return end
    pcall(function()
        hum.PlatformStand = false
        hum:SetStateEnabled(Enum.HumanoidStateType.FallingDown, true)
        hum:SetStateEnabled(Enum.HumanoidStateType.Ragdoll, true)
        hum:ChangeState(Enum.HumanoidStateType.GettingUp)
    end)
end

local function forceCharCollide(char, state)
    if not char then return end
    for _, part in ipairs(char:GetDescendants()) do
        if part:IsA("BasePart") then
            part.CanCollide = state
        end
    end
end

local function flingCore(target, velocity, durationOrOpts)
    if not target or target == LP then return end
    local myRoot = getRoot(LP)
    local targetRoot = getRoot(target)
    if not myRoot or not targetRoot then return end
    if targetRoot.Anchored then return end

    local maxDur = 2.8
    local angular = Vector3.new(math.random(-1200, 1200), math.random(-1200, 1200), math.random(-1200, 1200))
    if type(durationOrOpts) == "table" then
        maxDur = durationOrOpts.duration or maxDur
        angular = durationOrOpts.angular or angular
    elseif type(durationOrOpts) == "number" then
        maxDur = math.clamp(durationOrOpts * 0.45, 0.8, 5.0)
    end

    local origCF = myRoot.CFrame
    local myHum = getHumanoid(LP)
    flingDepth = flingDepth + 1

    if myHum then
        pcall(function()
            myHum:SetStateEnabled(Enum.HumanoidStateType.FallingDown, false)
            myHum:SetStateEnabled(Enum.HumanoidStateType.Ragdoll, false)
        end)
    end

    local deadline = tick() + maxDur
    local step = 0
    while not unloaded and tick() < deadline do
        myRoot = getRoot(LP)
        local tRoot = getRoot(target)
        if not myRoot or not tRoot or tRoot.Anchored then break end

        local tHum = getHumanoid(target)
        if tHum and tHum.Health <= 0 then break end
        if tHum and tHum.Sit and tHum.SeatPart and tHum.SeatPart.Anchored then break end
        if tRoot.AssemblyLinearVelocity.Magnitude > 110 then break end

        local myH = getHumanoid(LP)
        if myH and myH.Health <= 0 then break end

        forceCharCollide(LP.Character, true)
        bindPhysRep(myRoot, tRoot)

        step = step + 1
        local tVel = tRoot.AssemblyLinearVelocity
        local pred = tRoot.Position + tVel * 0.065
        -- Slight deterministic sweep around center-of-mass avoids tunneling past moving targets
        local jitter = Vector3.new(
            ((step % 3) - 1) * 0.45,
            (((step + 1) % 3) - 1) * 0.35,
            (((step + 2) % 3) - 1) * 0.45
        )
        local safePos = safeFloorY(pred + jitter)
        myRoot.CFrame = CFrame.new(safePos) * CFrame.Angles(step * 1.1, step * 1.7, step * 0.9)
        myRoot.AssemblyLinearVelocity = velocity
        myRoot.AssemblyAngularVelocity = angular
        RunService.PreSimulation:Wait()
    end

    clearPhysRep(getRoot(LP))
    flingDepth = math.max(0, flingDepth - 1)

    -- Stabilize and return cleanly to pre-fling position
    local settleUntil = tick() + 0.65
    while not unloaded and tick() < settleUntil do
        local r = getRoot(LP)
        if not r then break end
        r.AssemblyLinearVelocity = Vector3.zero
        r.AssemblyAngularVelocity = Vector3.zero
        r.CFrame = origCF
        RunService.Heartbeat:Wait()
    end
    local r = getRoot(LP)
    if r then
        r.AssemblyLinearVelocity = Vector3.zero
        r.AssemblyAngularVelocity = Vector3.zero
        r.CFrame = origCF
    end
    restoreHumanoidState(getHumanoid(LP))
end

local function spinlaunchCore(target)
    flingCore(target, Vector3.new(MAX_FLING * 0.6, MAX_FLING, MAX_FLING * 0.6), {
        duration = 2.6,
        angular = Vector3.new(0, 3500, 0),
    })
end

-- Shared proximity defense helper used by protect, guardian, mineguard, lockdown, bodyguard, autoprotect
local function scanAndDefendAnchor(anchorPos, radius, cds, cdKeyPrefix, excludePlayer)
    local now = tick()
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= LP and p ~= excludePlayer and not isWhitelisted(p) then
            local pRoot = getRoot(p)
            if pRoot then
                local dist = (pRoot.Position - anchorPos).Magnitude
                local cdKey = cdKeyPrefix .. tostring(p.UserId)
                local last = cds[cdKey] or 0
                if dist < radius and (now - last) > 2.4 then
                    cds[cdKey] = now
                    local dir = pRoot.Position - anchorPos
                    dir = dir.Magnitude > 0 and dir.Unit or Vector3.new(1, 0, 0)
                    task.spawn(flingCore, p, flingVel(dir + Vector3.new(0, 0.55, 0)), 4)
                end
            end
        end
    end
end

-- ══════════════════════════════════════════════════════════════════
--  DATA TABLES
-- ══════════════════════════════════════════════════════════════════
local copypastas = {
    lenny="( ͡° ͜ʖ ͡°)",
    uwu="OwO whats this? *notices ur bulge* hehe uwu",
    navy="What the sigma? I pulled up to the USS Ronald Reagan in my battleship destroyer. All the other sailors started laughing at me. I silenced them with a single look.",
    amogus="AMOGUS AMOGUS AMOGUS sus. The body was not an impostor.",
    gigachad="Yes, I am the Gigachad. My jawline could cut diamonds. My presence alone raises testosterone.",
    npc="No thoughts. Head empty. Only vibes.",
    based="Based and redpilled. The establishment fears this individual.",
    omega="Omega lul. This is so sad Alexa play Despacito.",
    sigma="Rise and grind. No days off. Sigma grindset. I don't have friends, I have employees.",
    senate="I AM THE SENATE.",
    wendys="Sir this is a Wendy's.",
    skill="Skill issue. Have you considered getting good?",
    grass="Touch grass. Seriously. Go outside. Right now. Close the game.",
    nerd="Actually, as an avid enjoyer of this game, I must inform you that-",
    blud="Blud really thought he was cooked fr fr no cap on god.",
    rizz="My rizz is unmatched. I could charm the sun out of the sky.",
    bonk="BONK. Go to horny jail. Directly to jail. Do not pass go.",
    shrek="What are you doing in my swamp?! This is MY swamp!",
    bee="According to all known laws of aviation, there is no way a bee should be able to fly. Its wings are too small to get its fat little body off the ground.",
    demure="Very demure. Very mindful. Very cutesy. Not too much, not too little.",
    ohio="Only in Ohio. This is peak Ohio behavior right here. Calling the Ohio authorities.",
    hawk="HAWK TUAH and spit on that thang.",
    slay="Slay queen. We are so back. The haters did NOT win today.",
    yap="THE YAPPING. It will not stop. Someone make it stop. I am begging.",
    delulu="Main character syndrome at its finest. We are witnessing delulu in its natural habitat.",
    party="Nobody: ... Absolutely nobody: ... This person in this server right now:",
    minion="Bello! Poopaye! Tulaliloo ti amo! La boda! Underwear!",
    senator="I will not be taking questions at this time. This is a closed session.",
    gamer="I have been gaming since before you were born. I have seen civilizations rise and fall. I have clipped things that would make you weep.",
    npc2="*quest marker appears above your head* Ah, traveler. You have finally arrived. I have been waiting here since the server started.",
    karenmode="I would like to speak with the administrator of this experience.",
    sigma2="NOBODY WILL UNDERSTAND. I walk alone. I carry the weight of my own grind.",
    realest="Keeping it 100. No cap. On god. Facts. Period. That's real talk.",
    among="I was in the vents. You saw me in the vents. And yet here we are, acting surprised.",
    villain="Every villain has an origin story. Mine starts right here, in this Roblox server.",
    philosophy="If a player gets flung and no one is around to see it, did it even happen? Yes. I saw it. It was beautiful.",
    support="Thank you for calling customer support. Your fling is very important to us. Current wait time: immediately.",
    council="The Council has reviewed your gameplay and reached a verdict. The verdict is: skill issue.",
    tutorial="Welcome to the tutorial. Step 1: Don't be in this server. Unfortunately you are already in this server. Proceeding to Step 2.",
}

local copypastaKeys = {}
for k in pairs(copypastas) do table.insert(copypastaKeys, k) end
table.sort(copypastaKeys)

local roasts = {
    "Your gear score is as low as your standards.",
    "I've seen better movement from a default Roblox character.",
    "Your username told me everything I needed to know about you.",
    "You play Roblox at max brightness. I can tell from the energy.",
    "Your mom bought you Robux once and you never recovered from the entitlement.",
    "You type with two fingers and I know it.",
    "The only thing you've killed is your teammates' motivation.",
    "You remind me of a free model, functional but deeply embarrassing.",
    "Your character looks like a tax audit in human form.",
    "Even the NPCs think you're cringe.",
    "You're the reason this server has a reporting feature.",
    "Your entire existence in this server is a cry for help.",
    "You built different. Unfortunately that building has structural damage.",
    "If you were a tool you'd be a blunt one.",
    "I've seen better strategies from a bot set to random.",
    "Your ping is the most interesting thing about you.",
    "You're carrying this team. Unfortunately it's as a deadweight.",
    "You bought the premium battle pass and still play like this.",
    "Your join date said 2021. Your skill level says day one.",
    "Even your character's idle animation looks nervous.",
    "You have the energy of someone who reports chat messages.",
    "Three hours in this server and you've contributed nothing but presence.",
    "Your entire move set is a tutorial that never ended.",
    "If effort were a currency you'd be in debt.",
    "You're the reason default controls exist.",
    "I've seen more coordination from a ragdoll.",
    "You have all the gear and absolutely none of the skill.",
    "Your strategy is what happens when you remove strategy from the equation.",
    "You play like you're being charged per input.",
    "Genuinely impressive how consistently below average you are.",
    "You have the reflexes of a loading screen.",
    "Watching you play is like watching paint dry but the paint is also struggling.",
    "Your presence in this server has been noted and found unimpressive.",
    "You move through this game like you have a mandatory 2-second delay.",
    "I checked and there's no record of you ever doing anything useful here.",
    "You have the energy of someone whose tutorial isn't finished yet.",
    "If this was a job interview you'd have been escorted out already.",
    "Your character has better coordination than your inputs allow.",
}

local compliments = {
    " is honestly one of the best players in this server",
    " has my respect ngl",
    " actually seems like a genuinely cool person",
    " has some solid moves I will not lie",
    " is carrying the vibe of this entire server",
    " showed up and immediately the energy improved",
    " is lowkey built different in the best way",
    " is kinda based and I respect it",
    " has a future. Bright one.",
    " walked in and I felt a shift in the server's atmosphere.",
    "'s character looks clean. Respectable drip.",
    " has a name I actually remember and that means something.",
    " is operating at a level this server didn't deserve.",
    " just did something impressive and I refuse to let it go unacknowledged.",
}

local crimes = {
    "being cringe in a public server","having a username that required a double take",
    "existing in my immediate vicinity","talking during someone's speedrun attempt",
    "maintaining a critically low gear score","ironically using the default character past 2020",
    "typing with two fingers at a competitive pace","being an NPC main in a skills-based environment",
    "touching the decorative void fences","standing directly in a spawn zone for more than 30 seconds",
    "asking what the objective is halfway through the match",
    "having their volume at maximum in a no-talking-heads zone",
    "purchasing something that didn't help them",
    "entering this server without bringing anything of value",
    "breathing in the direction of someone else's speedrun",
}

local punishments = {
    "eternal noclip imprisonment with no known end date",
    "void fling at dawn, carried out immediately",
    "one thousand consecutive spinlaunches",
    "being followed everywhere by the bot for the rest of the session",
    "mandatory walkspeed confiscation effective immediately",
    "megafling effective immediately upon sentencing",
    "community service: being flung directly into every other player",
    "orbital strike to be carried out at the court's discretion",
    "permanent haunt protocol with zero grace period",
    "three hours of relentless mode followed by a trial review",
    "being anchored in place and subjected to !question for forty minutes",
    "spinlaunch every 90 seconds for the remainder of the session",
}

local exposes = {
    " has been googling 'how to get better at roblox' since 2019 with no results",
    " eats lunch alone and codes in notepad without line numbers",
    " bought 400 robux and spent it all on a hat that clips through their head",
    " secretly uses keyboard stickers to remember controls",
    " paused a cutscene to google a word used in the dialogue",
    " has autocorrect on while gaming on mobile and hasn't turned it off",
    " has been in this server for three hours without saying a single word",
    " pre-registered for a roblox event and completely forgot to attend",
    " has a folder labeled 'screenshots' full of their own character standing still",
    " submitted a bug report about a feature that is working correctly",
    " named their starter character after themselves",
    " has 'roblox' in their search history more than their own name",
    " typed their password into the chat window once and hoped nobody noticed",
    " has never actually read the patch notes but pretends they have",
    " once asked if Roblox has a story mode",
}

local news_headlines = {
    "BREAKING: Local player discovered to have zero brain cells. Investigation enters third week.",
    "BREAKING: Server stability at critical low following yesterday's fling incident. Officials blame physics.",
    "BREAKING: Player attempts to escape the void. Fails. Attempts again. Fails again. Still attempting.",
    "BREAKING: Witnesses report seeing alt in three places at once. Scientists issue statement saying they are not okay.",
    "BREAKING: Local guild disbands after losing fling battle. Zero survivors. Statement forthcoming.",
    "BREAKING: Player walks in straight line for eight seconds. World record pending verification.",
    "BREAKING: Physics engine hospitalized following altercation with spinlaunch. Condition critical.",
    "BREAKING: Roblox economists confirm gear spend has not correlated with skill improvement.",
    "BREAKING: Server population down 60% following one (1) fling. Experts describe it as completely warranted.",
    "BREAKING: Area man refuses to read the tutorial. Dies immediately. Requests second tutorial.",
    "BREAKING: Sources confirm that this player has been standing in the same spot for eleven minutes.",
    "BREAKING: Mysterious bot shows up and ruins everyone's day. No suspects at this time.",
    "BREAKING: Local player seen arguing with a wall for seven minutes. Wall wins on points.",
    "BREAKING: Roblox officials confirm that no, there is no pause button, and yes, that is their fault.",
    "BREAKING: Player spawns, immediately gets flung. Respawns. Immediately gets flung again. This is their third try.",
}

local hypes = {
    "LETS GOOO %s IS BUILT DIFFERENT WE RIDE AT DAWN",
    "%s just showed up and I feel safer already. We're in good hands.",
    "%s said nothing and somehow the server vibes improved 40 percent.",
    "the legend %s has arrived. respect the drip. respect the energy.",
    "everyone be quiet %s is thinking. do not interrupt the process.",
    "%s carried. what a performance. what a specimen. what a time to be alive.",
    "W %s. absolute W. hall of fame. undeniable.",
    "%s walks in and the temperature changes. that's just science.",
    "i don't know %s personally but I would die for them. that's where we're at.",
    "scientists have confirmed that %s is operating at a frequency the rest of us can't hear.",
}

local taunt_lines = {
    "I would explain what just happened but I don't think you'd understand.",
    "Nothing personal. Actually it was a little personal.",
    "You can't block physics.",
    "I operate outside your ability to report me.",
    "Skill issue. Structural skill issue. Foundational.",
    "I'd say sorry but the trajectory was too clean.",
    "That was art. I am an artist. You were the canvas.",
    "Take your time respawning. I'll be here.",
    "Consider this a complimentary tutorial.",
    "No hard feelings. Actually some hard feelings. Specifically toward you.",
    "I didn't come here to be reasonable and I think that's clear now.",
    "The simulation chose you specifically for that and I don't make the rules.",
}

local greetings = {
    "hey %s! welcome in!","oh nice %s is here. this just got interesting.",
    "respects to %s for showing up today","good timing %s we were just talking about you",
    "%s arrives and the energy shifts. noted.","yo %s how's it going out there",
    "oh there's %s. everyone act normal.","the server acknowledges %s. proceed.",
}

local triviaQuestions = {
    {q="What year did Roblox officially launch to the public?", a={"2006"}},
    {q="What is the default Roblox currency called?", a={"robux"}},
    {q="What scripting language does Roblox use?", a={"luau","lua"}},
    {q="What was Roblox originally named in beta (2004)?", a={"dynablocks"}},
    {q="How many studs is a default Roblox character roughly tall?", a={"5","5.5","6"}},
    {q="What color is the classic Roblox noob's torso?", a={"blue"}},
    {q="What classic Roblox tool lets you blow up bricks?", a={"rocket launcher","trowel","bomb","timebomb"}},
    {q="What service holds all active players in Roblox?", a={"players"}},
}

local eightBallAnswers = {
    "Yes, definitely.", "Without a doubt.", "Outlook good.", "Signs point to yes.",
    "Ask again later.", "Cannot predict now.", "Concentrate and ask again.",
    "Don't count on it.", "My sources say no.", "Outlook not so good.", "Very doubtful.",
    "Physics says absolutely not.",
}

local EMOTE_IDS = {
    wave   = {r6 = "rbxassetid://128777973", r15 = "rbxassetid://507770239"},
    cheer  = {r6 = "rbxassetid://129423030", r15 = "rbxassetid://507770677"},
    laugh  = {r6 = "rbxassetid://129423131", r15 = "rbxassetid://507770818"},
    point  = {r6 = "rbxassetid://128853357", r15 = "rbxassetid://507770453"},
    dance  = {r6 = "rbxassetid://182435998", r15 = "rbxassetid://507771019"},
    dance2 = {r6 = "rbxassetid://182436842", r15 = "rbxassetid://507776043"},
    dance3 = {r6 = "rbxassetid://182436935", r15 = "rbxassetid://507777268"},
}
local activeEmoteTrack = nil

-- ══════════════════════════════════════════════════════════════════
--  CHAT LISTENER HELPER (SUPPORTS BOTH LEGACY & TEXTCHATSERVICE)
-- ══════════════════════════════════════════════════════════════════
local function hookAllChat(callback)
    local conns = {}
    local function handleMsg(player, text)
        if unloaded or not player or type(text) ~= "string" then return end
        callback(player, text)
    end
    for _, p in ipairs(Players:GetPlayers()) do
        table.insert(conns, p.Chatted:Connect(function(msg) handleMsg(p, msg) end))
    end
    table.insert(conns, Players.PlayerAdded:Connect(function(p)
        table.insert(conns, p.Chatted:Connect(function(msg) handleMsg(p, msg) end))
    end))
    if TextChatService then
        local ok, conn = pcall(function()
            return TextChatService.MessageReceived:Connect(function(tcm)
                if tcm and tcm.TextSource then
                    local p = Players:GetPlayerByUserId(tcm.TextSource.UserId)
                    if p then handleMsg(p, tcm.Text) end
                end
            end)
        end)
        if ok and conn then table.insert(conns, conn) end
    end
    return function()
        for _, c in ipairs(conns) do
            pcall(function() c:Disconnect() end)
        end
    end
end

-- ══════════════════════════════════════════════════════════════════
--  COMMANDS
-- ══════════════════════════════════════════════════════════════════
local Commands = {}
local parseAndExecute

-- ─── MULTI-BOT & CONFIG ────────────────────────────────────────────────────
Commands["setid"] = function(a)
    local id = tonumber(a[1]) if not id then return end
    BOT_INDEX = math.max(1, math.floor(id))
    recalcBotOffsets()
    fireChat("[bot id: " .. BOT_INDEX .. " / " .. MAX_BOTS .. "]")
end

Commands["setmax"] = function(a)
    local n = tonumber(a[1]) if not n then return end
    MAX_BOTS = math.max(1, math.floor(n))
    recalcBotOffsets()
    fireChat("[max bots: " .. MAX_BOTS .. "]")
end

Commands["botinfo"] = function()
    fireChat(string.format("[bot %d/%d | phase: %.2f rad | stalk: %d | stealth: %s]",
        BOT_INDEX, MAX_BOTS, BOT_PHASE, BOT_STALK_DIST, tostring(STEALTH_MODE)))
end

Commands["ping"] = function()
    local pingMs = math.floor((LP:GetNetworkPing() or 0) * 1000)
    fireChat(string.format("[bot %d/%d online | ping: %dms]", BOT_INDEX, MAX_BOTS, pingMs), true)
end

Commands["prefix"] = function(args)
    if not args[1] or args[1] == "" then return end
    PREFIX = args[1]
    fireChat("[prefix set to '" .. PREFIX .. "']")
end

Commands["stealth"] = function(args)
    local mode = args[1] and args[1]:lower() or ""
    if mode == "on" or mode == "true" then STEALTH_MODE = true
    elseif mode == "off" or mode == "false" then STEALTH_MODE = false
    else STEALTH_MODE = not STEALTH_MODE end
    notifyLocal("BotControl", "Stealth mode: " .. tostring(STEALTH_MODE))
    if not STEALTH_MODE then fireChat("[stealth mode: OFF]") end
end

-- ─── MULTI-MASTER / WHITELIST / KOS ────────────────────────────────────────
Commands["addmaster"] = function(args)
    if not args[1] then return end
    local p = findPlayer(args[1])
    local name = p and p.Name or args[1]
    for _, n in ipairs(MASTER_NAMES) do
        if n:lower() == name:lower() then fireChat("[" .. name .. " is already a master]") return end
    end
    table.insert(MASTER_NAMES, name)
    fireChat("[master added: " .. name .. "]")
end

Commands["removemaster"] = function(args)
    if not args[1] then return end
    local q = args[1]:lower()
    for i, name in ipairs(MASTER_NAMES) do
        if name:lower() == q then
            table.remove(MASTER_NAMES, i)
            fireChat("[master removed: " .. name .. "]")
            return
        end
    end
    fireChat("[master not found: " .. args[1] .. "]")
end

Commands["masters"] = function()
    fireChat("[masters (" .. #MASTER_NAMES .. "): " .. table.concat(MASTER_NAMES, ", ") .. "]")
end

Commands["whitelist"] = function(args)
    local p = findPlayer(args[1]) if not p then return end
    whitelist[p.UserId] = true
    blacklist[p.UserId] = nil
    fireChat("[whitelisted: " .. p.Name .. "]")
end

Commands["unwhitelist"] = function(args)
    local p = findPlayer(args[1]) if not p then return end
    whitelist[p.UserId] = nil
    fireChat("[unwhitelisted: " .. p.Name .. "]")
end

Commands["whitelist_list"] = function()
    local names = {}
    for _, p in ipairs(Players:GetPlayers()) do
        if whitelist[p.UserId] then table.insert(names, p.Name) end
    end
    fireChat("[whitelist: " .. (#names > 0 and table.concat(names, ", ") or "none") .. "]")
end

local function ensureKosLoop()
    if isLoopActive("kos") then return end
    local cds = {}
    startLoop("kos", function()
        local now = tick()
        for uid in pairs(blacklist) do
            local p = Players:GetPlayerByUserId(uid)
            if p and p ~= LP and not isWhitelisted(p) then
                local r = getRoot(p)
                local h = getHumanoid(p)
                if r and (not h or h.Health > 0) and (now - (cds[uid] or 0)) > 2.5 then
                    cds[uid] = now
                    task.spawn(flingCore, p, flingVel(Vector3.new(math.random(-6, 6), 8, math.random(-6, 6)), MAX_FLING), 4)
                end
            end
        end
    end, {category = "combat", charBound = false, interval = 0.25})
end

Commands["blacklist"] = function(args)
    local p = findTarget(args[1], false) if not p then return end
    blacklist[p.UserId] = true
    ensureKosLoop()
    fireChat("[KOS enabled on: " .. p.Name .. "]")
end
Commands["kos"] = Commands["blacklist"]

Commands["unblacklist"] = function(args)
    local p = findPlayer(args[1]) if not p then return end
    blacklist[p.UserId] = nil
    if not next(blacklist) then stopLoop("kos") end
    fireChat("[KOS removed: " .. p.Name .. "]")
end
Commands["unkos"] = Commands["unblacklist"]

Commands["kos_list"] = function()
    local names = {}
    for uid in pairs(blacklist) do
        local p = Players:GetPlayerByUserId(uid)
        table.insert(names, p and p.Name or tostring(uid))
    end
    fireChat("[KOS: " .. (#names > 0 and table.concat(names, ", ") or "none") .. "]")
end

-- ─── MOVEMENT & FORMATIONS ─────────────────────────────────────────────────
Commands["tp"] = function(args)
    local target = findPlayer(args[1]) if not target or target == LP then return end
    local myRoot = getRoot(LP) local tRoot = getRoot(target)
    if myRoot and tRoot then myRoot.CFrame = tRoot.CFrame * botFollowOffset() end
end

Commands["goto"] = function(args)
    local x, y, z = tonumber(args[1]), tonumber(args[2]), tonumber(args[3])
    if not (x and y and z) then return end
    local root = getRoot(LP) if root then root.CFrame = CFrame.new(x, y, z) end
end

Commands["tptome"] = function()
    local target = currentSender or getMaster()
    local myRoot = getRoot(LP) local mRoot = getRoot(target)
    if myRoot and mRoot and target ~= LP then myRoot.CFrame = mRoot.CFrame * botFollowOffset() end
end

Commands["follow"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    local offset = botFollowOffset(tonumber(args[2]))
    startLoop("follow", function()
        local myRoot = getRoot(LP) local tRoot = getRoot(target)
        if myRoot and tRoot then myRoot.CFrame = tRoot.CFrame * offset end
    end, {physTarget = function() return getRoot(target) end})
end
Commands["unfollow"] = function() stopLoop("follow") end

Commands["stalk"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    local dist = tonumber(args[2]) or BOT_STALK_DIST
    startLoop("stalk", function()
        local myRoot = getRoot(LP) local tRoot = getRoot(target)
        if myRoot and tRoot then myRoot.CFrame = tRoot.CFrame * CFrame.new(0, 0, dist) end
    end, {physTarget = function() return getRoot(target) end})
end
Commands["unstalk"] = function() stopLoop("stalk") end

Commands["ghost"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    local ghostOffset = CFrame.new((BOT_INDEX - 1) * 0.3, (BOT_INDEX - 1) * 0.1, (BOT_INDEX - 1) * 0.3)
    startLoop("ghost", function()
        local myRoot = getRoot(LP) local tRoot = getRoot(target)
        if myRoot and tRoot then myRoot.CFrame = tRoot.CFrame * ghostOffset end
    end, {physTarget = function() return getRoot(target) end})
end
Commands["unghost"] = function() stopLoop("ghost") end

Commands["puppet"] = function()
    local master = currentSender or getMaster() if not master or master == LP then return end
    startLoop("puppet", function()
        local myRoot = getRoot(LP) local mRoot = getRoot(master)
        if myRoot and mRoot then
            local mirrorAngle = BOT_PHASE + math.pi
            myRoot.CFrame = mRoot.CFrame * CFrame.new(math.cos(mirrorAngle) * BOT_FOLLOW_DIST, 0, math.sin(mirrorAngle) * BOT_FOLLOW_DIST)
        end
    end)
end
Commands["unpuppet"] = function() stopLoop("puppet") end

Commands["line"] = function(args)
    local target = args[1] and findTarget(args[1]) or getMaster()
    if not target or target == LP then return end
    local spacing = tonumber(args[2]) or 3.5
    local side = (BOT_INDEX % 2 == 1 and 1 or -1) * math.ceil(BOT_INDEX / 2) * spacing
    startLoop("line", function()
        local myRoot = getRoot(LP) local tRoot = getRoot(target)
        if myRoot and tRoot then myRoot.CFrame = tRoot.CFrame * CFrame.new(side, 0, 2) end
    end)
end
Commands["unline"] = function() stopLoop("line") end

Commands["vformation"] = function(args)
    local target = args[1] and findTarget(args[1]) or getMaster()
    if not target or target == LP then return end
    local spacing = tonumber(args[2]) or 3.5
    local rank = math.ceil(BOT_INDEX / 2)
    local side = (BOT_INDEX % 2 == 1 and 1 or -1) * rank * spacing
    local back = rank * spacing
    startLoop("vformation", function()
        local myRoot = getRoot(LP) local tRoot = getRoot(target)
        if myRoot and tRoot then myRoot.CFrame = tRoot.CFrame * CFrame.new(side, 0, back) end
    end)
end
Commands["unvformation"] = function() stopLoop("vformation") end

Commands["stack"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    local yOff = 5 * BOT_INDEX
    startLoop("stack", function()
        local myRoot = getRoot(LP) local tRoot = getRoot(target)
        if myRoot and tRoot then
            myRoot.CFrame = CFrame.new(tRoot.Position + Vector3.new(0, yOff, 0))
            myRoot.AssemblyLinearVelocity = Vector3.zero
        end
    end, {physTarget = function() return getRoot(target) end})
end
Commands["unstack"] = function() stopLoop("stack") end

Commands["swarm"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    local t0 = tick()
    startLoop("swarm", function()
        local t = (tick() - t0) * 6 + BOT_PHASE
        local myRoot = getRoot(LP) local tRoot = getRoot(target)
        if myRoot and tRoot then
            local pos = tRoot.Position + Vector3.new(math.cos(t * 1.3) * 4, math.sin(t * 2.1) * 3 + 2, math.sin(t * 1.7) * 4)
            myRoot.CFrame = CFrame.lookAt(pos, tRoot.Position)
            myRoot.AssemblyLinearVelocity = Vector3.zero
        end
    end, {physTarget = function() return getRoot(target) end})
end
Commands["unswarm"] = function() stopLoop("swarm") end

Commands["orbit"] = function(args)
    local target = findTarget(args[1]) local radius = tonumber(args[2]) or 8
    if not target then return end
    local startT = tick()
    startLoop("orbit", function()
        local angle = (tick() - startT) * 1.8 + BOT_PHASE
        local myRoot = getRoot(LP) local tRoot = getRoot(target)
        if myRoot and tRoot then
            local pos = tRoot.Position + Vector3.new(math.cos(angle) * radius, 0, math.sin(angle) * radius)
            myRoot.CFrame = CFrame.lookAt(pos, tRoot.Position)
        end
    end, {physTarget = function() return getRoot(target) end})
end
Commands["unorbit"] = function() stopLoop("orbit") end

Commands["circle"] = function(args)
    local target = findTarget(args[1]) local radius = tonumber(args[2]) or 6
    if not target then return end
    local startT = tick()
    startLoop("circle", function()
        local angle = (tick() - startT) * 5 + BOT_PHASE
        local myRoot = getRoot(LP) local tRoot = getRoot(target)
        if myRoot and tRoot then
            myRoot.CFrame = CFrame.new(tRoot.Position + Vector3.new(math.cos(angle) * radius, 0, math.sin(angle) * radius))
        end
    end, {physTarget = function() return getRoot(target) end})
end
Commands["uncircle"] = function() stopLoop("circle") end

Commands["encircle"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    local startT = tick()
    startLoop("encircle", function()
        local angle = (tick() - startT) * 12 + BOT_PHASE
        local myRoot = getRoot(LP) local tRoot = getRoot(target)
        if myRoot and tRoot then
            myRoot.CFrame = CFrame.new(tRoot.Position + Vector3.new(math.cos(angle) * 1.5, 0, math.sin(angle) * 1.5))
        end
    end, {physTarget = function() return getRoot(target) end})
end
Commands["unencircle"] = function() stopLoop("encircle") end

Commands["patrol"] = function(args)
    local p1 = findTarget(args[1]) local p2 = findTarget(args[2])
    if not p1 or not p2 then return end
    local goTo = 1
    startLoop("patrol", function()
        local root = getRoot(LP) local t1Root = getRoot(p1) local t2Root = getRoot(p2)
        if not root or not t1Root or not t2Root then return end
        local destRoot = goTo == 1 and t1Root or t2Root
        if (root.Position - destRoot.Position).Magnitude < 5 then goTo = goTo == 1 and 2 or 1 end
        local hum = getHumanoid(LP) if hum then hum:MoveTo(destRoot.Position) end
    end)
end
Commands["unpatrol"] = function() stopLoop("patrol") end

Commands["stare"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    startLoop("stare", function()
        local myRoot = getRoot(LP) local tRoot = getRoot(target)
        if myRoot and tRoot then myRoot.CFrame = CFrame.lookAt(myRoot.Position, tRoot.Position) end
    end, {physTarget = function() return getRoot(target) end})
end
Commands["unstare"] = function() stopLoop("stare") end

Commands["face_all"] = function()
    startLoop("face_all", function()
        local myRoot = getRoot(LP) if not myRoot then return end
        local sum, count = Vector3.zero, 0
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LP then
                local r = getRoot(p)
                if r then sum = sum + r.Position count = count + 1 end
            end
        end
        if count > 0 then myRoot.CFrame = CFrame.lookAt(myRoot.Position, sum / count) end
    end)
end
Commands["unface_all"] = function() stopLoop("face_all") end

Commands["spin"] = function(args)
    local speed = math.rad(tonumber(args[1]) or 12)
    startLoop("spin", function()
        local root = getRoot(LP) if root then root.CFrame = root.CFrame * CFrame.Angles(0, speed, 0) end
    end)
end
Commands["unspin"] = function() stopLoop("spin") end

Commands["helicopter"] = function(args)
    local speed = math.rad(tonumber(args[1]) or 35)
    local myRoot = getRoot(LP)
    local hoverY = myRoot and (myRoot.Position.Y + 6) or 20
    startLoop("helicopter", function()
        local root = getRoot(LP)
        if root then
            local p = root.Position
            root.CFrame = CFrame.new(p.X, hoverY, p.Z) * (root.CFrame - root.Position) * CFrame.Angles(0, speed, 0)
            root.AssemblyLinearVelocity = Vector3.zero
        end
    end)
end
Commands["unhelicopter"] = function() stopLoop("helicopter") end

Commands["bounce"] = function()
    startLoop("bounce", function()
        local hum = getHumanoid(LP) if hum then hum.Jump = true end
    end)
end
Commands["unbounce"] = function() stopLoop("bounce") end

Commands["dance2"] = function()
    startLoop("dance2", function()
        local root = getRoot(LP)
        if root then
            root.CFrame = root.CFrame
                * CFrame.Angles(math.rad(math.random(-20, 20)), math.rad(math.random(-20, 20)), math.rad(math.random(-20, 20)))
                * CFrame.new((math.random() - 0.5) * 0.5, (math.random() - 0.5) * 0.5, (math.random() - 0.5) * 0.5)
        end
    end)
end
Commands["undance2"] = function() stopLoop("dance2") end

Commands["freeze"] = function()
    local hum = getHumanoid(LP)
    if hum then
        spoofEnabled = true
        hum.WalkSpeed = 0
        hum.JumpHeight = 0
    end
end

Commands["unfreeze"] = function()
    local hum = getHumanoid(LP)
    if hum then
        hum.WalkSpeed = DEFAULT_WS
        hum.JumpHeight = DEFAULT_JH
        spoofEnabled = false
    end
end

Commands["stop"] = function()
    stopCategory("movement")
    stopCategory("combat")
    local hum = getHumanoid(LP) local root = getRoot(LP)
    if hum and root then hum:MoveTo(root.Position) end
end

Commands["ws"] = function(args)
    local val = math.clamp(tonumber(args[1]) or DEFAULT_WS, 0, 10000)
    local hum = getHumanoid(LP)
    if hum then
        spoofEnabled = (val ~= DEFAULT_WS)
        hum.WalkSpeed = val
    end
end

Commands["jh"] = function(args)
    local val = math.clamp(tonumber(args[1]) or DEFAULT_JH, 0, 1000)
    local hum = getHumanoid(LP)
    if hum then
        spoofEnabled = (val ~= DEFAULT_JH)
        hum.JumpHeight = val
    end
end

Commands["cwalk"] = function(args)
    local speed = math.clamp(tonumber(args[1]) or 40, 1, 500)
    local last = tick()
    startLoop("cwalk", function()
        local now = tick()
        local dt = math.min(now - last, 0.1)
        last = now
        local root = getRoot(LP)
        local hum = getHumanoid(LP)
        if root and hum and hum.MoveDirection.Magnitude > 0.05 then
            root.CFrame = root.CFrame + hum.MoveDirection * (speed * dt)
        end
    end, {event = RunService.RenderStepped})
end
Commands["uncwalk"] = function() stopLoop("cwalk") end

Commands["fly"] = function(args)
    local speed = math.clamp(tonumber(args[1]) or 50, 5, 500)
    local last = tick()
    local root0 = getRoot(LP)
    local lockPos = root0 and (root0.Position + Vector3.new(0, 6, 0)) or Vector3.new(0, 20, 0)
    startLoop("fly", function()
        local now = tick()
        local dt = math.min(now - last, 0.1)
        last = now
        local root = getRoot(LP)
        local hum = getHumanoid(LP)
        if root and hum then
            if hum.MoveDirection.Magnitude > 0.05 then
                lockPos = lockPos + hum.MoveDirection * (speed * dt)
            end
            if hum.Jump then lockPos = lockPos + Vector3.new(0, speed * dt, 0) end
            root.CFrame = CFrame.new(lockPos) * (root.CFrame - root.Position)
            root.AssemblyLinearVelocity = Vector3.zero
            hum:ChangeState(Enum.HumanoidStateType.Freefall)
        end
    end, {event = RunService.Heartbeat, onStop = function() restoreHumanoidState(getHumanoid(LP)) end})
end
Commands["unfly"] = function() stopLoop("fly") end

Commands["jump"] = function() local hum = getHumanoid(LP) if hum then hum.Jump = true end end
Commands["sit"]  = function() local hum = getHumanoid(LP) if hum then hum.Sit = true end end
Commands["trip"] = function() local hum = getHumanoid(LP) if hum then pcall(hum.ChangeState, hum, Enum.HumanoidStateType.FallingDown) end end

Commands["swim"] = function()
    startLoop("swim", function()
        local hum = getHumanoid(LP)
        if hum then
            pcall(hum.SetStateEnabled, hum, Enum.HumanoidStateType.Swimming, true)
            pcall(hum.ChangeState, hum, Enum.HumanoidStateType.Swimming)
        end
    end, {onStop = function() restoreHumanoidState(getHumanoid(LP)) end})
end
Commands["unswim"] = function() stopLoop("swim") end

Commands["gravity"] = function(args)
    workspace.Gravity = math.clamp(tonumber(args[1]) or DEFAULT_GRAV, 0, 1000)
end
Commands["resetgrav"] = function() workspace.Gravity = DEFAULT_GRAV end

Commands["noclip"] = function()
    if isLoopActive("noclip") then
        stopLoop("noclip")
        return
    end
    noclipSaved = {}
    startLoop("noclip", function()
        if flingDepth > 0 then return end
        local char = LP.Character
        if char then
            for _, p in ipairs(char:GetDescendants()) do
                if p:IsA("BasePart") then
                    if noclipSaved[p] == nil then
                        noclipSaved[p] = p.CanCollide
                    end
                    if p.CanCollide then p.CanCollide = false end
                end
            end
        end
    end, {
        category = "utility",
        charBound = false,
        event = RunService.PreSimulation,
        onStop = function()
            for part, wasCollide in pairs(noclipSaved) do
                if part and part.Parent then
                    pcall(function() part.CanCollide = wasCollide end)
                end
            end
            noclipSaved = {}
        end,
    })
end
Commands["unnoclip"] = function() stopLoop("noclip") end

Commands["nearest"] = function()
    local target = findTarget("nearest")
    local myRoot = getRoot(LP) local tRoot = getRoot(target)
    if myRoot and tRoot then myRoot.CFrame = tRoot.CFrame * botFollowOffset() end
end

Commands["farthest"] = function()
    local target = findTarget("farthest")
    local myRoot = getRoot(LP) local tRoot = getRoot(target)
    if myRoot and tRoot then myRoot.CFrame = tRoot.CFrame * botFollowOffset() end
end

-- ─── STEALTH & SELF-DEFENSE TOGGLES ────────────────────────────────────────
Commands["antifling"] = function()
    startLoop("antifling", function()
        if flingDepth > 0 then return end
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LP and p.Character then
                for _, part in ipairs(p.Character:GetDescendants()) do
                    if part:IsA("BasePart") and part.CanCollide then
                        part.CanCollide = false
                    end
                end
            end
        end
        local myRoot = getRoot(LP)
        if myRoot and not isLoopActive("rocket") and myRoot.AssemblyLinearVelocity.Magnitude > 140 then
            myRoot.AssemblyLinearVelocity = Vector3.zero
            myRoot.AssemblyAngularVelocity = Vector3.zero
        end
    end, {category = "utility", charBound = false, event = RunService.PreSimulation})
    fireChat("[antifling ON]")
end
Commands["unantifling"] = function() stopLoop("antifling") fireChat("[antifling OFF]") end

Commands["antivoid"] = function()
    local lastSafeCF = getRoot(LP) and getRoot(LP).CFrame
    pcall(function() workspace.FallenPartsDestroyHeight = -50000 end)
    startLoop("antivoid", function()
        local root = getRoot(LP)
        if not root then return end
        local limit = (origFallenY or -500) + 25
        if root.Position.Y < limit then
            root.AssemblyLinearVelocity = Vector3.zero
            root.AssemblyAngularVelocity = Vector3.zero
            root.CFrame = checkpointCF or lastSafeCF or CFrame.new(root.Position.X, limit + 30, root.Position.Z)
        else
            local hum = getHumanoid(LP)
            if hum and hum.FloorMaterial ~= Enum.Material.Air then
                lastSafeCF = root.CFrame
            end
        end
    end, {
        category = "utility",
        charBound = false,
        onStop = function()
            pcall(function() workspace.FallenPartsDestroyHeight = origFallenY end)
        end,
    })
    fireChat("[antivoid ON]")
end
Commands["unantivoid"] = function() stopLoop("antivoid") fireChat("[antivoid OFF]") end

Commands["antisit"] = function()
    startLoop("antisit", function()
        local hum = getHumanoid(LP)
        if hum then
            pcall(hum.SetStateEnabled, hum, Enum.HumanoidStateType.Seated, false)
            if hum.Sit then hum.Sit = false end
        end
    end, {
        category = "utility",
        charBound = false,
        onStop = function()
            local hum = getHumanoid(LP)
            if hum then pcall(hum.SetStateEnabled, hum, Enum.HumanoidStateType.Seated, true) end
        end,
    })
    fireChat("[antisit ON]")
end
Commands["unantisit"] = function() stopLoop("antisit") fireChat("[antisit OFF]") end

-- ─── POSITIONAL & TROLL UTILITY ────────────────────────────────────────────
Commands["above"] = function(args)
    local target = findTarget(args[1]) local height = tonumber(args[2]) or 10
    if not target then return end
    startLoop("above", function()
        local myRoot = getRoot(LP) local tRoot = getRoot(target)
        if myRoot and tRoot then
            myRoot.CFrame = CFrame.new(tRoot.Position + Vector3.new(0, height + (BOT_INDEX - 1) * 2, 0))
        end
    end, {physTarget = function() return getRoot(target) end})
end
Commands["unabove"] = function() stopLoop("above") end

Commands["below"] = function(args)
    local target = findTarget(args[1]) local depth = tonumber(args[2]) or 3
    if not target then return end
    startLoop("below", function()
        local myRoot = getRoot(LP) local tRoot = getRoot(target)
        if myRoot and tRoot then
            myRoot.CFrame = CFrame.new(safeFloorY(tRoot.Position - Vector3.new(0, depth + (BOT_INDEX - 1), 0)))
        end
    end, {physTarget = function() return getRoot(target) end})
end
Commands["unbelow"] = function() stopLoop("below") end

Commands["headsit"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    startLoop("headsit", function()
        local myRoot = getRoot(LP) local tRoot = getRoot(target) local hum = getHumanoid(LP)
        if hum then hum.Sit = true end
        if myRoot and tRoot then
            myRoot.CFrame = tRoot.CFrame * CFrame.new(0, 2.2 + (BOT_INDEX - 1) * 1.5, 0)
            myRoot.AssemblyLinearVelocity = Vector3.zero
        end
    end, {onStop = function() local h = getHumanoid(LP) if h then h.Sit = false end end})
end
Commands["unheadsit"] = function() stopLoop("headsit") end

Commands["backpack"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    startLoop("backpack", function()
        local myRoot = getRoot(LP) local tRoot = getRoot(target) local hum = getHumanoid(LP)
        if hum then hum.Sit = true end
        if myRoot and tRoot then
            myRoot.CFrame = tRoot.CFrame * CFrame.new(0, 0.4, 1.3 + (BOT_INDEX - 1) * 0.8)
            myRoot.AssemblyLinearVelocity = Vector3.zero
        end
    end, {onStop = function() local h = getHumanoid(LP) if h then h.Sit = false end end})
end
Commands["unbackpack"] = function() stopLoop("backpack") end

Commands["carpet"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    startLoop("carpet", function()
        local myRoot = getRoot(LP) local tRoot = getRoot(target)
        if myRoot and tRoot then
            myRoot.CFrame = tRoot.CFrame * CFrame.new(0, -2.5, 0) * CFrame.Angles(math.rad(90), 0, 0)
            myRoot.AssemblyLinearVelocity = Vector3.zero
        end
    end, {onStop = function() restoreHumanoidState(getHumanoid(LP)) end})
end
Commands["uncarpet"] = function() stopLoop("carpet") end

Commands["bang"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    local t0 = tick()
    startLoop("bang", function()
        local myRoot = getRoot(LP) local tRoot = getRoot(target)
        if myRoot and tRoot then
            local z = 1.2 + math.sin((tick() - t0) * 18) * 0.9
            myRoot.CFrame = tRoot.CFrame * CFrame.new(0, 0, z)
            myRoot.AssemblyLinearVelocity = Vector3.zero
        end
    end)
end
Commands["unbang"] = function() stopLoop("bang") end

Commands["worm"] = function()
    local t0 = tick()
    startLoop("worm", function()
        local root = getRoot(LP)
        if root then
            local phase = (tick() - t0) * 10
            root.CFrame = root.CFrame * CFrame.Angles(0, math.sin(phase) * 0.08, 0) + root.CFrame.LookVector * 0.25
        end
    end)
end
Commands["unworm"] = function() stopLoop("worm") end

Commands["surrogate"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    startLoop("surrogate", function()
        local myRoot = getRoot(LP) local tRoot = getRoot(target)
        local master = getMaster() local mRoot = master and getRoot(master)
        if myRoot and tRoot and mRoot then
            myRoot.CFrame = CFrame.new((tRoot.Position + mRoot.Position) / 2)
        elseif myRoot and tRoot then
            myRoot.CFrame = tRoot.CFrame * botFollowOffset()
        end
    end, {physTarget = function() return getRoot(target) end})
end
Commands["unsurrogate"] = function() stopLoop("surrogate") end

Commands["mirror"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    startLoop("mirror", function()
        local myRoot = getRoot(LP) local tRoot = getRoot(target)
        local master = getMaster() local mRoot = master and getRoot(master)
        if myRoot and tRoot then
            if mRoot then
                local offset = tRoot.Position - mRoot.Position
                if offset.Magnitude > 0 then myRoot.CFrame = CFrame.new(tRoot.Position + offset.Unit * 4) end
            else
                myRoot.CFrame = tRoot.CFrame * CFrame.new(-BOT_FOLLOW_DIST, 0, 0)
            end
        end
    end, {physTarget = function() return getRoot(target) end})
end
Commands["unmirror"] = function() stopLoop("mirror") end

Commands["distract"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    local startT = tick()
    startLoop("distract", function()
        local angle = (tick() - startT) * 7 + BOT_PHASE
        local myRoot = getRoot(LP) local tRoot = getRoot(target)
        if myRoot and tRoot then
            myRoot.CFrame = CFrame.new(tRoot.Position + Vector3.new(math.cos(angle) * 2, 1.5, math.sin(angle) * 2))
        end
    end, {physTarget = function() return getRoot(target) end})
end
Commands["undistract"] = function() stopLoop("distract") end

Commands["creep"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    local hum = getHumanoid(LP) if hum then hum.WalkSpeed = 3 end
    startLoop("creep", function()
        local tRoot = getRoot(target) local hum2 = getHumanoid(LP)
        if tRoot and hum2 then hum2:MoveTo((tRoot.CFrame * CFrame.new(0, 0, BOT_STALK_DIST)).Position) end
    end, {onStop = function() local h = getHumanoid(LP) if h then h.WalkSpeed = DEFAULT_WS end end})
end
Commands["uncreep"] = function() stopLoop("creep") end

Commands["camo"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    local offset = CFrame.new((BOT_INDEX - 1) * 0.1, 0, (BOT_INDEX - 1) * 0.1)
    startLoop("camo", function()
        local myRoot = getRoot(LP) local tRoot = getRoot(target)
        if myRoot and tRoot then myRoot.CFrame = tRoot.CFrame * offset end
    end, {physTarget = function() return getRoot(target) end})
end
Commands["uncamo"] = function() stopLoop("camo") end

Commands["poltergeist"] = function()
    startLoop("poltergeist", function()
        local root = getRoot(LP)
        local players = Players:GetPlayers()
        local pick = players[math.random(#players)]
        local pRoot = pick and pick ~= LP and getRoot(pick)
        if root and pRoot then
            root.CFrame = pRoot.CFrame * CFrame.new(math.random(-15, 15), 0, math.random(-15, 15))
        end
    end, {interval = 2.8})
end
Commands["unpoltergeist"] = function() stopLoop("poltergeist") end

Commands["paranoia"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    startLoop("paranoia", function()
        local root = getRoot(LP) local tRoot = getRoot(target)
        if root and tRoot then
            root.CFrame = tRoot.CFrame * CFrame.new((math.random() - 0.5) * 2, 0, math.random(1, 3))
            task.wait(0.12 + math.random() * 0.25)
            local r2 = getRoot(LP) local tr2 = getRoot(target)
            if r2 and tr2 then
                r2.CFrame = tr2.CFrame * CFrame.new(math.random(-30, 30), math.random(0, 20), math.random(-30, 30))
            end
        end
    end, {interval = 1.6})
end
Commands["unparanoia"] = function() stopLoop("paranoia") end

-- ─── MINE ──────────────────────────────────────────────────────────────────
Commands["mine"] = function(args)
    local targetPlayer = args[1] and findTarget(args[1]) or findTarget("random")
    if not targetPlayer then return end
    local pRoot = getRoot(targetPlayer) if not pRoot then return end
    local spotX = pRoot.Position.X + math.random(-15, 15)
    local spotZ = pRoot.Position.Z + math.random(-15, 15)
    local groundY = findGroundY(spotX, spotZ)
    if not groundY then fireChat("[mine] no ground found") return end
    local mineY = groundY - 5
    local minePos = Vector3.new(spotX, mineY, spotZ)
    local noclipWasActive = isLoopActive("noclip")
    if not noclipWasActive then Commands["noclip"]() end
    local cds = {}

    startLoop("mine", function()
        if flingDepth > 0 then return end
        local root = getRoot(LP)
        if not root then return end
        root.CFrame = CFrame.new(minePos)
        root.AssemblyLinearVelocity = Vector3.zero
        root.AssemblyAngularVelocity = Vector3.zero
        local now = tick()
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LP and not isWhitelisted(p) then
                local pR = getRoot(p)
                if pR then
                    local dx = math.abs(pR.Position.X - spotX)
                    local dz = math.abs(pR.Position.Z - spotZ)
                    local dy = pR.Position.Y - mineY
                    local last = cds[p.UserId] or 0
                    if dx < 5 and dz < 5 and dy > 0 and dy < 12 and (now - last) > 4 then
                        cds[p.UserId] = now
                        task.spawn(flingCore, p, flingVel(Vector3.new(math.random(-3, 3), 10, math.random(-3, 3)), MAX_FLING), 4)
                    end
                end
            end
        end
    end, {
        category = "combat",
        onStop = function()
            if not noclipWasActive and isLoopActive("noclip") then
                stopLoop("noclip")
            end
        end,
    })
end
Commands["unmine"] = function() stopLoop("mine") end

-- ─── PHYSICS / UTILITY ─────────────────────────────────────────────────────
Commands["anchor"] = function()
    local root = getRoot(LP) if not root then return end
    local anchorCF = root.CFrame
    startLoop("anchor", function()
        local r = getRoot(LP)
        if r then
            r.CFrame = anchorCF
            r.AssemblyLinearVelocity = Vector3.zero
            r.AssemblyAngularVelocity = Vector3.zero
        end
    end)
end
Commands["unanchor"] = function() stopLoop("anchor") end

Commands["levitate"] = function(args)
    local height = tonumber(args[1]) or 20
    startLoop("levitate", function()
        local r = getRoot(LP)
        if r then
            r.CFrame = CFrame.new(r.Position.X, height, r.Position.Z)
            r.AssemblyLinearVelocity = Vector3.new(r.AssemblyLinearVelocity.X, 0, r.AssemblyLinearVelocity.Z)
        end
    end)
end
Commands["unlevitate"] = function() stopLoop("levitate") end

Commands["rocket"] = function(args)
    local power = math.min(tonumber(args[1]) or 200, MAX_FLING)
    startLoop("rocket", function()
        local r = getRoot(LP)
        if r then r.AssemblyLinearVelocity = Vector3.new(r.AssemblyLinearVelocity.X, power, r.AssemblyLinearVelocity.Z) end
    end)
end
Commands["unrocket"] = function() stopLoop("rocket") end

Commands["chill"] = function()
    local hum = getHumanoid(LP) if hum then hum.Sit = true hum.WalkSpeed = 0 end
    startLoop("godmode", function()
        local h = getHumanoid(LP)
        if h and h.Health < h.MaxHealth then h.Health = h.MaxHealth end
    end, {category = "utility", charBound = false})
end
Commands["unchill"] = function()
    stopLoop("godmode")
    local hum = getHumanoid(LP)
    if hum then hum.Sit = false hum.WalkSpeed = DEFAULT_WS end
end

Commands["checkpoint"] = function()
    local root = getRoot(LP)
    if root then checkpointCF = root.CFrame fireChat("[checkpoint saved]") end
end

Commands["save_pos"] = function(args)
    local name = args[1] or "default"
    local root = getRoot(LP)
    if root then savedPositions[name] = root.CFrame fireChat("[pos '" .. name .. "' saved]") end
end

Commands["load_pos"] = function(args)
    local name = args[1] or "default"
    local root = getRoot(LP) if not root then return end
    if name == "checkpoint" and checkpointCF then root.CFrame = checkpointCF
    elseif savedPositions[name] then root.CFrame = savedPositions[name] end
end

Commands["autoreturn"] = function(args)
    if not checkpointCF then
        local root = getRoot(LP) if root then checkpointCF = root.CFrame end
    end
    local threshold = tonumber(args[1]) or 20
    startLoop("autoreturn", function()
        local root = getRoot(LP)
        if root and checkpointCF then
            if (root.Position - checkpointCF.Position).Magnitude > threshold then
                root.AssemblyLinearVelocity = Vector3.zero
                root.CFrame = checkpointCF
            end
        end
    end, {category = "utility", charBound = false})
end
Commands["unautoreturn"] = function() stopLoop("autoreturn") end

-- ─── FLING ─────────────────────────────────────────────────────────────────
Commands["fling"]      = function(a) local t = findTarget(a[1]) if not t then return end flingCore(t, flingVel(Vector3.new(math.random(-10, 10), 5, math.random(-10, 10)))) end
Commands["skyfling"]   = function(a) local t = findTarget(a[1]) if not t then return end flingCore(t, flingVel(Vector3.new(math.random(-3, 3), 10, math.random(-3, 3)))) end
Commands["voidfling"]  = function(a) local t = findTarget(a[1]) if not t then return end flingCore(t, flingVel(Vector3.new(math.random(-5, 5), -8, math.random(-5, 5)))) end
Commands["spinlaunch"] = function(a) local t = findTarget(a[1]) if not t then return end spinlaunchCore(t) end
Commands["megafling"]  = function(a) local t = findTarget(a[1]) if not t then return end flingCore(t, flingVel(Vector3.new(math.random(-8, 8), 6, math.random(-8, 8)), MAX_FLING), 8) end
Commands["slap"]       = function(a) local t = findTarget(a[1]) if not t then return end local r = getRoot(LP) local tr = getRoot(t) if r and tr then flingCore(t, flingVel((tr.CFrame.RightVector * (math.random(1, 2) == 1 and 1 or -1)) + Vector3.new(0, 0.35, 0), 9000), 2) end end
Commands["uppercut"]   = function(a) local t = findTarget(a[1]) if not t then return end flingCore(t, flingVel(Vector3.new(0, 1, 0), MAX_FLING), 3) end

Commands["meteor"] = function(args)
    local t = findTarget(args[1]) if not t then return end
    local myRoot = getRoot(LP) local tRoot = getRoot(t)
    if not myRoot or not tRoot then return end
    myRoot.CFrame = CFrame.new(tRoot.Position + Vector3.new(0, 80, 0))
    task.wait(0.15)
    flingCore(t, flingVel(Vector3.new(0, -1, 0), MAX_FLING), 5)
end

Commands["bowling"] = function()
    local myRoot = getRoot(LP) if not myRoot then return end
    local dir = myRoot.CFrame.LookVector
    for i = 1, 30 do
        local r = getRoot(LP)
        if not r then break end
        forceCharCollide(LP.Character, true)
        r.AssemblyLinearVelocity = dir * 180
        r.AssemblyAngularVelocity = Vector3.new(0, 1500, 0)
        RunService.PreSimulation:Wait()
    end
    local r = getRoot(LP)
    if r then r.AssemblyLinearVelocity = Vector3.zero r.AssemblyAngularVelocity = Vector3.zero end
end

Commands["snipe"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    local tRoot = getRoot(target) if not tRoot then return end
    flingCore(target, flingVel(tRoot.CFrame.LookVector + Vector3.new(0, 2, 0), MAX_FLING), 4)
end

Commands["karma"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    local tRoot = getRoot(target) if not tRoot then return end
    local vel = tRoot.AssemblyLinearVelocity
    local dir = vel.Magnitude > 1 and vel or Vector3.new(math.random(-8, 8), 4, math.random(-8, 8))
    flingCore(target, flingVel(dir, MAX_FLING), 5)
end

Commands["catapult"] = function(args)
    local target = findTarget(args[1]) local dirName = (args[2] or "up"):lower()
    if not target then return end
    local dirs = {
        n = Vector3.new(0, 1, -1), s = Vector3.new(0, 1, 1), e = Vector3.new(1, 1, 0), w = Vector3.new(-1, 1, 0),
        up = Vector3.new(0, 1, 0), down = Vector3.new(0, -1, 0), ne = Vector3.new(1, 1, -1), nw = Vector3.new(-1, 1, -1),
        se = Vector3.new(1, 1, 1), sw = Vector3.new(-1, 1, 1),
    }
    flingCore(target, flingVel(dirs[dirName] or dirs["up"], MAX_FLING))
end

Commands["chain"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    local tRoot = getRoot(target) if not tRoot then return end
    local nearest, nearDist = nil, math.huge
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= LP and p ~= target then
            local r = getRoot(p)
            if r then
                local d = (r.Position - tRoot.Position).Magnitude
                if d < nearDist then nearDist = d nearest = p end
            end
        end
    end
    if nearest then
        local nRoot = getRoot(nearest)
        if nRoot then flingCore(target, flingVel(nRoot.Position - tRoot.Position + Vector3.new(0, 2, 0))) end
    end
end

Commands["combo"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    task.spawn(function()
        spinlaunchCore(target) task.wait(0.3)
        flingCore(target, flingVel(Vector3.new(math.random(-3, 3), 10, math.random(-3, 3))), 4) task.wait(0.5)
        flingCore(target, flingVel(Vector3.new(math.random(-3, 3), -8, math.random(-3, 3))), 4)
    end)
end

Commands["execute"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    task.spawn(function()
        for _ = 1, 2 do spinlaunchCore(target) task.wait(0.25) end
        flingCore(target, flingVel(Vector3.new(0, -1, 0), MAX_FLING), 5)
    end)
end

Commands["assassinate"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    task.spawn(function()
        local root = getRoot(LP) local tRoot = getRoot(target)
        if root and tRoot then
            root.CFrame = tRoot.CFrame * CFrame.new(0, 0, 2.5)
            task.wait(0.2)
            flingCore(target, flingVel(Vector3.new(math.random(-5, 5), 6, math.random(-5, 5)), MAX_FLING), 6)
        end
    end)
end

Commands["pummel"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    task.spawn(function()
        flingDepth = flingDepth + 1
        for _ = 1, 15 do
            local root = getRoot(LP) local tRoot = getRoot(target)
            if root and tRoot then
                forceCharCollide(LP.Character, true)
                root.CFrame = tRoot.CFrame * CFrame.new((math.random() - 0.5) * 2, 0, (math.random() - 0.5) * 2)
                root.AssemblyLinearVelocity = flingVel(Vector3.new(math.random(-6, 6), 3, math.random(-6, 6)), math.random(3000, 8000))
            end
            task.wait(0.07)
        end
        flingDepth = math.max(0, flingDepth - 1)
    end)
end

Commands["juggle"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    startLoop("juggle", function()
        flingCore(target, flingVel(Vector3.new(math.random(-2, 2), 10, math.random(-2, 2))), 3)
    end, {category = "combat", interval = 1.2})
end
Commands["unjuggle"] = function() stopLoop("juggle") end

Commands["relentless"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    startLoop("relentless", function()
        flingCore(target, flingVel(Vector3.new(math.random(-8, 8), 5, math.random(-8, 8))), 4)
    end, {category = "combat", interval = 1.0})
end
Commands["unrelentless"] = function() stopLoop("relentless") end

Commands["volley"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    local dir = 1
    startLoop("volley", function()
        if dir == 1 then
            flingCore(target, flingVel(Vector3.new(math.random(-2, 2), 10, math.random(-2, 2))), 3)
        else
            flingCore(target, flingVel(Vector3.new(math.random(-3, 3), -8, math.random(-3, 3))), 3)
        end
        dir = -dir
    end, {category = "combat", interval = 1.0})
end
Commands["unvolley"] = function() stopLoop("volley") end

Commands["orbitfling"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    local t0 = tick()
    local lastHit = 0
    startLoop("orbitfling", function()
        local now = tick()
        local angle = (now - t0) * 6 + BOT_PHASE
        local myRoot = getRoot(LP) local tRoot = getRoot(target)
        if myRoot and tRoot then
            myRoot.CFrame = CFrame.new(tRoot.Position + Vector3.new(math.cos(angle) * 5, 0, math.sin(angle) * 5))
            if (now - lastHit) > 2.8 then
                lastHit = now
                task.spawn(flingCore, target, flingVel(Vector3.new(math.random(-6, 6), 6, math.random(-6, 6)), 10000), 3)
            end
        end
    end, {category = "combat"})
end
Commands["unorbitfling"] = function() stopLoop("orbitfling") end

Commands["tripwire"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    startLoop("tripwire", function()
        local myRoot = getRoot(LP) local tRoot = getRoot(target)
        if myRoot and tRoot then
            forceCharCollide(LP.Character, true)
            myRoot.CFrame = tRoot.CFrame * CFrame.new(0, -2.1, -1.6) * CFrame.Angles(0, 0, math.rad(90))
            myRoot.AssemblyLinearVelocity = Vector3.new(0, 120, 0)
        end
    end, {category = "combat", event = RunService.PreSimulation})
end
Commands["untripwire"] = function() stopLoop("tripwire") end

Commands["pingpong"] = function(args)
    local target = findTarget(args[1]) local p2 = findTarget(args[2])
    if not target or not p2 then return end
    local spawnPos = getRoot(target) and getRoot(target).Position
    local direction = 1
    startLoop("pingpong", function()
        local tRoot = getRoot(target) local p2Root = getRoot(p2)
        if tRoot and p2Root and spawnPos then
            local destPos = direction == 1 and p2Root.Position or spawnPos
            local dir = destPos - tRoot.Position
            flingCore(target, flingVel(dir + Vector3.new(0, 3, 0), 12000), 3)
            direction = -direction
        end
    end, {category = "combat", interval = 1.2})
end
Commands["unpingpong"] = function() stopLoop("pingpong") end

Commands["counterfling"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    local cd = 0
    startLoop("counterfling", function()
        local now = tick() local tRoot = getRoot(target)
        if tRoot and (now - cd) > 1.5 and tRoot.AssemblyLinearVelocity.Magnitude > 50 then
            cd = now
            task.spawn(flingCore, target, flingVel(Vector3.new(math.random(-8, 8), 6, math.random(-8, 8)), MAX_FLING), 4)
        end
    end, {category = "combat"})
end
Commands["uncounterfling"] = function() stopLoop("counterfling") end

Commands["revenge"] = function()
    local cd = 0
    startLoop("revenge", function()
        local now = tick()
        if (now - cd) < 2 then return end
        local myRoot = getRoot(LP) if not myRoot then return end
        if flingDepth == 0 and myRoot.AssemblyLinearVelocity.Magnitude > 75 then
            local closest, nearDist = nil, 16
            for _, p in ipairs(Players:GetPlayers()) do
                if p ~= LP and not isWhitelisted(p) then
                    local r = getRoot(p)
                    if r then
                        local d = (r.Position - myRoot.Position).Magnitude
                        if d < nearDist then nearDist = d closest = p end
                    end
                end
            end
            if closest then
                cd = now
                task.spawn(flingCore, closest, flingVel(Vector3.new(math.random(-6, 6), 8, math.random(-6, 6)), MAX_FLING), 4)
            end
        end
    end, {category = "defense", charBound = false})
    fireChat("[revenge mode ON]")
end
Commands["unrevenge"] = function() stopLoop("revenge") fireChat("[revenge mode OFF]") end

Commands["orbital"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    task.spawn(function()
        flingCore(target, flingVel(Vector3.new(math.random(-2, 2), 10, math.random(-2, 2)), MAX_FLING), 4)
        task.wait(0.8)
        flingCore(target, flingVel(Vector3.new(math.random(-3, 3), -10, math.random(-3, 3)), MAX_FLING), 4)
    end)
end

Commands["yeet"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    local tRoot = getRoot(target) if not tRoot then return end
    local away = Vector3.new(tRoot.Position.X, 0, tRoot.Position.Z)
    flingCore(target, flingVel(away + Vector3.new(0, 4, 0)))
end

Commands["flingme"] = function()
    local root = getRoot(LP)
    if root then
        root.AssemblyLinearVelocity = flingVel(Vector3.new(math.random(-6, 6), 8, math.random(-6, 6)))
        root.AssemblyAngularVelocity = Vector3.new(math.random(-1200, 1200), math.random(-1200, 1200), math.random(-1200, 1200))
    end
end

Commands["flingall"] = function()
    task.spawn(function()
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LP and not isWhitelisted(p) then
                flingCore(p, flingVel(Vector3.new(math.random(-8, 8), 5, math.random(-8, 8))), 3)
            end
        end
    end)
end

Commands["massfling"] = function()
    task.spawn(function()
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LP and not isWhitelisted(p) then
                spinlaunchCore(p)
            end
        end
    end)
end

Commands["flingbomb"] = function()
    task.spawn(function()
        flingDepth = flingDepth + 1
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LP and not isWhitelisted(p) then
                local root = getRoot(LP) local tRoot = getRoot(p)
                if root and tRoot then
                    forceCharCollide(LP.Character, true)
                    root.CFrame = tRoot.CFrame
                    root.AssemblyLinearVelocity = flingVel(Vector3.new(math.random(-8, 8), 4, math.random(-8, 8)))
                    root.AssemblyAngularVelocity = Vector3.new(math.random(-1000, 1000), math.random(-1000, 1000), math.random(-1000, 1000))
                    task.wait(0.12)
                end
            end
        end
        flingDepth = math.max(0, flingDepth - 1)
    end)
end

Commands["nuke"] = function()
    task.spawn(function()
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LP and not isWhitelisted(p) then
                flingCore(p, flingVel(Vector3.new(math.random(-3, 3), -10, math.random(-3, 3)), MAX_FLING), 4)
            end
        end
    end)
end

Commands["massacre"] = function()
    task.spawn(function()
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LP and not isWhitelisted(p) then
                flingCore(p, flingVel(Vector3.new(math.random(-8, 8), 6, math.random(-8, 8)), MAX_FLING), 6)
            end
        end
    end)
end

-- ─── PROTECT / DEFEND ──────────────────────────────────────────────────────
Commands["protect"] = function(args)
    local target = findPlayer(args[1]) if not target or target == LP then return end
    local radius = tonumber(args[2]) or 15
    local cds = {}
    startLoop("protect", function()
        local tRoot = getRoot(target) if not tRoot then return end
        scanAndDefendAnchor(tRoot.Position, radius, cds, "prot_", target)
    end, {category = "defense", charBound = false})
end
Commands["unprotect"] = function() stopLoop("protect") end

Commands["guardian"] = function(args)
    local target = findPlayer(args[1]) if not target or target == LP then return end
    local radius = tonumber(args[2]) or 12
    local cds = {}
    local offset = botFollowOffset()
    startLoop("guardian", function()
        local myRoot = getRoot(LP) local tRoot = getRoot(target)
        if myRoot and tRoot then
            myRoot.CFrame = tRoot.CFrame * offset
            scanAndDefendAnchor(tRoot.Position, radius, cds, "guard_", target)
        end
    end, {category = "defense"})
end
Commands["unguardian"] = function() stopLoop("guardian") end

Commands["bodyguard"] = function(args)
    local target = (args[1] and findPlayer(args[1])) or currentSender or getMaster()
    if not target or target == LP then return end
    local radius = tonumber(args[2]) or 14
    local cds = {}
    local startT = tick()
    startLoop("bodyguard", function()
        local myRoot = getRoot(LP) local tRoot = getRoot(target)
        if myRoot and tRoot then
            local angle = (tick() - startT) * 1.4 + BOT_PHASE
            local pos = tRoot.Position + Vector3.new(math.cos(angle) * 4.5, 0, math.sin(angle) * 4.5)
            myRoot.CFrame = CFrame.lookAt(pos, tRoot.Position)
            scanAndDefendAnchor(tRoot.Position, radius, cds, "bg_", target)
        end
    end, {category = "defense"})
end
Commands["unbodyguard"] = function() stopLoop("bodyguard") end

Commands["autoprotect"] = function(args)
    local radius = tonumber(args[1]) or 12
    local cds = {}
    startLoop("autoprotect", function()
        for _, mName in ipairs(MASTER_NAMES) do
            local m = findPlayer(mName)
            local mRoot = m and m ~= LP and getRoot(m)
            if mRoot then
                scanAndDefendAnchor(mRoot.Position, radius, cds, mName .. "_", m)
            end
        end
    end, {category = "defense", charBound = false})
end
Commands["unautoprotect"] = function() stopLoop("autoprotect") end

Commands["shield"] = function(args)
    local target = findPlayer(args[1]) if not target or target == LP then return end
    startLoop("shield", function()
        local myRoot = getRoot(LP) local tRoot = getRoot(target)
        if not myRoot or not tRoot then return end
        local threat, threatDist = nil, math.huge
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LP and p ~= target and not isWhitelisted(p) then
                local pRoot = getRoot(p)
                if pRoot then
                    local d = (pRoot.Position - tRoot.Position).Magnitude
                    if d < threatDist then threatDist = d threat = p end
                end
            end
        end
        if threat then
            local tR = getRoot(threat)
            if tR then myRoot.CFrame = CFrame.new((tRoot.Position + tR.Position) / 2) end
        else
            myRoot.CFrame = tRoot.CFrame * CFrame.new(0, 0, -3)
        end
    end, {category = "defense", physTarget = function() return getRoot(target) end})
end
Commands["unshield"] = function() stopLoop("shield") end

Commands["intercept"] = function(args)
    local attacker = findTarget(args[1]) local victim = findPlayer(args[2])
    if not attacker or not victim or victim == LP then return end
    startLoop("intercept", function()
        local myRoot = getRoot(LP) local aRoot = getRoot(attacker) local vRoot = getRoot(victim)
        if myRoot and aRoot and vRoot then myRoot.CFrame = CFrame.new((aRoot.Position + vRoot.Position) / 2) end
    end, {category = "defense", physTarget = function() return getRoot(victim) end})
end
Commands["unintercept"] = function() stopLoop("intercept") end

Commands["no_move"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    local tRoot = getRoot(target) if not tRoot then return end
    local lockPos = tRoot.Position local cd = 0
    startLoop("no_move", function()
        local now = tick() local tR = getRoot(target)
        if tR and (now - cd) > 1.5 and (tR.Position - lockPos).Magnitude > 8 then
            cd = now
            task.spawn(flingCore, target, flingVel(lockPos - tR.Position, 10000), 3)
        end
    end, {category = "combat"})
end
Commands["unno_move"] = function() stopLoop("no_move") end

Commands["mineguard"] = function(args)
    local radius = tonumber(args[1]) or 10
    local cds = {}
    startLoop("mineguard", function()
        local myRoot = getRoot(LP) if not myRoot then return end
        scanAndDefendAnchor(myRoot.Position, radius, cds, "mg_", LP)
    end, {category = "defense"})
end
Commands["unmineguard"] = function() stopLoop("mineguard") end

Commands["lockdown"] = function(args)
    local radius = tonumber(args[1]) or 12
    local cds = {}
    startLoop("lockdown", function()
        for _, masterName in ipairs(MASTER_NAMES) do
            local master = findPlayer(masterName)
            local mRoot = master and getRoot(master)
            if mRoot then
                scanAndDefendAnchor(mRoot.Position, radius, cds, masterName .. "_", master)
            end
        end
    end, {category = "defense", charBound = false})
end
Commands["unlockdown"] = function() stopLoop("lockdown") end

Commands["tether"] = function(args)
    local target = findTarget(args[1]) local maxDist = tonumber(args[2]) or 20
    if not target then return end
    local cd = 0
    startLoop("tether", function()
        local now = tick() local myRoot = getRoot(LP) local tRoot = getRoot(target)
        if myRoot and tRoot and (now - cd) > 1.5 and (myRoot.Position - tRoot.Position).Magnitude > maxDist then
            cd = now
            local dir = myRoot.Position - tRoot.Position
            task.spawn(flingCore, target, flingVel(dir + Vector3.new(0, 2, 0), 10000), 3)
        end
    end, {category = "combat"})
end
Commands["untether"] = function() stopLoop("tether") end

Commands["barrier"] = function(args)
    local p1 = findPlayer(args[1]) local p2 = findPlayer(args[2])
    if not p1 or not p2 then return end
    startLoop("barrier", function()
        local myRoot = getRoot(LP) local r1 = getRoot(p1) local r2 = getRoot(p2)
        if myRoot and r1 and r2 then
            local mid = (r1.Position + r2.Position) / 2
            local along = (r2.Position - r1.Position)
            local shift = along.Magnitude > 0 and (along.Unit * (BOT_INDEX - 1) * 1.5) or Vector3.zero
            myRoot.CFrame = CFrame.new(mid + shift)
        end
    end, {category = "defense"})
end
Commands["unbarrier"] = function() stopLoop("barrier") end

-- ─── CHAOS / OFFENSIVE ─────────────────────────────────────────────────────
Commands["blackhole"] = function(args)
    local radius = tonumber(args[1]) or 20
    local cds = {}
    startLoop("blackhole", function()
        local myRoot = getRoot(LP) if not myRoot then return end
        local now = tick()
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LP and not isWhitelisted(p) then
                local pRoot = getRoot(p)
                if pRoot then
                    local dist = (pRoot.Position - myRoot.Position).Magnitude
                    local last = cds[p.UserId] or 0
                    if dist < radius and dist > 3 and (now - last) > 1.5 then
                        cds[p.UserId] = now
                        task.spawn(flingCore, p, flingVel(myRoot.Position - pRoot.Position, 8000), 3)
                    end
                end
            end
        end
    end, {category = "combat"})
end
Commands["unblackhole"] = function() stopLoop("blackhole") end

Commands["shockwave"] = function(args)
    local radius = tonumber(args[1]) or 20
    local myRoot = getRoot(LP) if not myRoot then return end
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= LP and not isWhitelisted(p) then
            local pRoot = getRoot(p)
            if pRoot and (pRoot.Position - myRoot.Position).Magnitude < radius then
                task.spawn(flingCore, p, flingVel((pRoot.Position - myRoot.Position) + Vector3.new(0, 2, 0)), 3)
            end
        end
    end
end

Commands["explosion"] = function(args)
    local radius = tonumber(args[1]) or 25
    local myRoot = getRoot(LP) if not myRoot then return end
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= LP and not isWhitelisted(p) then
            local pRoot = getRoot(p)
            if pRoot and (pRoot.Position - myRoot.Position).Magnitude < radius then
                task.spawn(flingCore, p, flingVel((pRoot.Position - myRoot.Position) + Vector3.new(0, 3, 0), MAX_FLING), 4)
            end
        end
    end
end

Commands["tornado"] = function(args)
    local radius = tonumber(args[1]) or 15
    local myRoot = getRoot(LP) if not myRoot then return end
    local targets = {}
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= LP and not isWhitelisted(p) then
            local pRoot = getRoot(p)
            if pRoot and (pRoot.Position - myRoot.Position).Magnitude < radius then table.insert(targets, p) end
        end
    end
    if #targets == 0 then return end
    local startT = tick()
    startLoop("tornado", function()
        local t = (tick() - startT) * 3
        local ct = targets[(math.floor(t) % #targets) + 1]
        local tRoot = getRoot(ct) local root = getRoot(LP)
        if root and tRoot then
            local angle = t * 8 + BOT_PHASE
            local offset = Vector3.new(math.cos(angle) * 3, 0, math.sin(angle) * 3)
            root.CFrame = CFrame.new(tRoot.Position + offset)
            if math.random(1, 25) == 1 then
                task.spawn(flingCore, ct, flingVel(offset + Vector3.new(0, 3, 0), 12000), 2)
            end
        end
    end, {category = "combat"})
end
Commands["untornado"] = function() stopLoop("tornado") end

Commands["tornado2"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    local t0 = tick()
    startLoop("tornado2", function()
        local t = (tick() - t0) * 10 + BOT_PHASE
        local myRoot = getRoot(LP) local tRoot = getRoot(target)
        if myRoot and tRoot then
            myRoot.CFrame = CFrame.new(tRoot.Position + Vector3.new(math.cos(t) * 5, (math.sin(t * 2) + 1) * 2, math.sin(t) * 5))
        end
    end, {category = "combat"})
end
Commands["untornado2"] = function() stopLoop("tornado2") end

Commands["mayhem"] = function()
    task.spawn(function()
        Commands["flingall"]() task.wait(0.4)
        Commands["shockwave"]({"30"}) task.wait(0.4)
        Commands["seizure"]({})
        task.delay(5, function() stopLoop("seizure") end)
        queueChat("MAYHEM HAS BEGUN") queueChat("GOD HELP US ALL")
    end)
end

Commands["overload"] = function()
    task.spawn(function()
        Commands["flingbomb"]() task.wait(1)
        Commands["flingall"]() task.wait(0.5)
        Commands["explosion"]({"40"})
    end)
end

Commands["chaos"] = function()
    startLoop("chaos", function()
        local targets = {}
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LP and not isWhitelisted(p) then table.insert(targets, p) end
        end
        if #targets > 0 then
            local t = targets[math.random(#targets)]
            local actions = {
                function() flingCore(t, flingVel(Vector3.new(math.random(-8, 8), 6, math.random(-8, 8)))) end,
                function() spinlaunchCore(t) end,
                function() flingCore(t, flingVel(Vector3.new(0, 1, 0), MAX_FLING), 4) end,
                function() Commands["shockwave"]({"15"}) end,
                function() queueChat(t.Name .. ", " .. roasts[math.random(#roasts)]) end,
                function() flingCore(t, flingVel(Vector3.new(math.random(-8, 8), -6, math.random(-8, 8)), MAX_FLING)) end,
            }
            actions[math.random(#actions)]()
        end
    end, {category = "combat", interval = 4.5})
end
Commands["unchaos"] = function() stopLoop("chaos") end

Commands["bamboozle"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    local offset = botFollowOffset()
    startLoop("follow", function()
        local myRoot = getRoot(LP) local tRoot = getRoot(target)
        if myRoot and tRoot then myRoot.CFrame = tRoot.CFrame * offset end
    end)
    task.delay(math.random(3, 6), function()
        stopLoop("follow")
        flingCore(target, flingVel(Vector3.new(math.random(-8, 8), 6, math.random(-8, 8)), MAX_FLING), 5)
        queueChat("bamboozled.")
    end)
end

Commands["duel"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    queueChat(target.Name .. ", I challenge you to a duel. Prepare yourself.")
    task.delay(1.5, function()
        Commands["orbit"]({target.Name, "5"})
        task.delay(4.5, function() stopLoop("orbit") spinlaunchCore(target) end)
    end)
end

Commands["tag"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    queueChat(target.Name .. " is IT!! everyone run!!!")
    Commands["ghost"]({target.Name})
    task.delay(3, function() stopLoop("ghost") spinlaunchCore(target) end)
end

Commands["taunt"] = function(args)
    local target = findPlayer(args[1]) local name = target and target.Name or ""
    fireChat((name ~= "" and (name .. ", ") or "") .. taunt_lines[math.random(#taunt_lines)])
end

Commands["grief"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    task.spawn(function()
        flingDepth = flingDepth + 1
        for _ = 1, 25 do
            local root = getRoot(LP) local tRoot = getRoot(target)
            if root and tRoot then
                forceCharCollide(LP.Character, true)
                root.CFrame = tRoot.CFrame
                root.AssemblyLinearVelocity = flingVel(Vector3.new(math.random(-5, 5), math.random(2, 6), math.random(-5, 5)))
            end
            task.wait(0.04)
        end
        flingDepth = math.max(0, flingDepth - 1)
    end)
end

Commands["grief_all"] = function()
    task.spawn(function()
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LP and not isWhitelisted(p) then
                task.spawn(Commands["grief"], {p.Name})
                task.wait(0.1)
            end
        end
    end)
end

Commands["rush"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    local hum = getHumanoid(LP) if hum then hum.WalkSpeed = 300 end
    startLoop("rush", function()
        local root2 = getRoot(LP) local tRoot = getRoot(target)
        if not root2 or not tRoot then stopLoop("rush") return end
        local dist = (root2.Position - tRoot.Position).Magnitude
        if dist < 4 then
            stopLoop("rush")
            flingCore(target, flingVel(tRoot.Position - root2.Position + Vector3.new(0, 2, 0), 9000), 3)
        else
            root2.CFrame = CFrame.lookAt(root2.Position, tRoot.Position)
            local h2 = getHumanoid(LP) if h2 then h2:MoveTo(tRoot.Position) end
        end
    end, {onStop = function() local h = getHumanoid(LP) if h then h.WalkSpeed = DEFAULT_WS end end})
end
Commands["unrush"] = function() stopLoop("rush") end

Commands["murder"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    task.spawn(function()
        for _ = 1, 3 do
            spinlaunchCore(target)
            task.wait(0.25)
        end
    end)
end

Commands["obliterate"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    task.spawn(function()
        spinlaunchCore(target)
        task.wait(0.2)
        flingCore(target, flingVel(Vector3.new(0, -1, 0), MAX_FLING), 5)
    end)
end

Commands["scatter"] = function()
    task.spawn(function()
        flingDepth = flingDepth + 1
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LP and not isWhitelisted(p) then
                local root = getRoot(LP) local tRoot = getRoot(p)
                if root and tRoot then
                    forceCharCollide(LP.Character, true)
                    root.CFrame = tRoot.CFrame
                    root.AssemblyLinearVelocity = flingVel(Vector3.new(math.random(-8, 8), 3, math.random(-8, 8)))
                    task.wait(0.1)
                end
            end
        end
        flingDepth = math.max(0, flingDepth - 1)
    end)
end

Commands["bringall"] = function()
    local master = currentSender or getMaster() if not master then return end
    local mRoot = getRoot(master) if not mRoot then return end
    task.spawn(function()
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LP and p ~= master and not isWhitelisted(p) then
                local tRoot = getRoot(p)
                if tRoot then
                    local dir = mRoot.Position - tRoot.Position
                    flingCore(p, flingVel(dir + Vector3.new(0, 3, 0), 6000), 2)
                end
            end
        end
    end)
end

Commands["tpall"] = function(args)
    local target = findPlayer(args[1]) if not target then return end
    local tRoot = getRoot(target) if not tRoot then return end
    task.spawn(function()
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LP and p ~= target and not isWhitelisted(p) then
                local pRoot = getRoot(p)
                if pRoot then
                    flingCore(p, flingVel((tRoot.Position - pRoot.Position) + Vector3.new(0, 2, 0), 10000), 2)
                end
            end
        end
    end)
end

Commands["drag"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    local cd = 0
    startLoop("drag", function()
        local now = tick() local master = getMaster()
        local tRoot = getRoot(target) local mRoot = master and getRoot(master)
        if tRoot and mRoot and (now - cd) > 1.8 and (mRoot.Position - tRoot.Position).Magnitude > 8 then
            cd = now
            task.spawn(flingCore, target, flingVel((mRoot.Position - tRoot.Position) + Vector3.new(0, 3, 0)), 3)
        end
    end, {category = "combat"})
end
Commands["undrag"] = function() stopLoop("drag") end

Commands["steal"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    local cd = 0
    startLoop("steal", function()
        local now = tick() local master = getMaster()
        local tRoot = getRoot(target) local mRoot = master and getRoot(master)
        if tRoot and mRoot and (now - cd) > 0.8 and (tRoot.Position - mRoot.Position).Magnitude > 5 then
            cd = now
            local dir = mRoot.Position - tRoot.Position
            local root = getRoot(LP)
            if root then
                forceCharCollide(LP.Character, true)
                root.CFrame = tRoot.CFrame
                root.AssemblyLinearVelocity = flingVel(dir + Vector3.new(0, 2, 0), 5000)
            end
        end
    end, {category = "combat"})
end
Commands["unsteal"] = function() stopLoop("steal") end

Commands["seizure"] = function(args)
    local target = findTarget(args[1])
    startLoop("seizure", function()
        local root = getRoot(LP) if not root then return end
        if target then
            local tRoot = getRoot(target)
            if tRoot then root.CFrame = tRoot.CFrame * CFrame.new(math.random(-3, 3), math.random(0, 2), math.random(-3, 3)) end
        else
            root.CFrame = root.CFrame * CFrame.new(math.random(-2, 2), math.random(0, 1), math.random(-2, 2))
        end
    end)
end
Commands["unseizure"] = function() stopLoop("seizure") end

Commands["haunt"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    startLoop("haunt", function()
        local root = getRoot(LP) local tRoot = getRoot(target)
        if root and tRoot then
            root.CFrame = tRoot.CFrame * CFrame.new(0, 0, 2)
            task.wait(0.65)
            local r2 = getRoot(LP) local tr2 = getRoot(target)
            if r2 and tr2 then
                r2.CFrame = tr2.CFrame * CFrame.new(math.random(-25, 25), 0, math.random(-25, 25))
            end
        end
    end, {interval = 1.3})
end
Commands["unhaunt"] = function() stopLoop("haunt") end

Commands["bump"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    local frame = 0
    startLoop("bump", function()
        frame = frame + 1
        if frame % 3 ~= 0 then return end
        local root = getRoot(LP) local tRoot = getRoot(target)
        if root and tRoot then
            forceCharCollide(LP.Character, true)
            root.CFrame = tRoot.CFrame * CFrame.new(0, 0, 1)
            root.AssemblyLinearVelocity = Vector3.new(math.random(-80, 80), 30, math.random(-80, 80))
        end
    end, {category = "combat"})
end
Commands["unbump"] = function() stopLoop("bump") end

Commands["block"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    startLoop("block", function()
        local root = getRoot(LP) local tRoot = getRoot(target)
        if root and tRoot then root.CFrame = CFrame.new(tRoot.Position + Vector3.new(0, 3.5, 0)) end
    end, {physTarget = function() return getRoot(target) end})
end
Commands["unblock"] = function() stopLoop("block") end

Commands["ragdoll"] = function(args)
    local n = math.clamp(tonumber(args[1]) or 3, 1, 10)
    task.spawn(function()
        for _ = 1, n do
            local hum = getHumanoid(LP) if hum then hum.Health = 0 end
            LP.CharacterAdded:Wait() task.wait(0.3)
        end
    end)
end

Commands["troll"] = function()
    local trolls = {
        function() Commands["flingme"]() end,
        function() Commands["seizure"]({}) task.delay(3, function() stopLoop("seizure") end) end,
        function() Commands["bounce"]() task.delay(3, function() stopLoop("bounce") end) end,
        function() Commands["spin"]({"25"}) task.delay(3, function() stopLoop("spin") end) end,
        function() Commands["ws"]({"300"}) task.delay(3, function() Commands["ws"]({tostring(DEFAULT_WS)}) end) end,
        function() Commands["rocket"]({"300"}) task.delay(4, function() stopLoop("rocket") end) end,
        function() Commands["dance2"]() task.delay(4, function() stopLoop("dance2") end) end,
    }
    trolls[math.random(#trolls)]()
end

-- ─── ANIMATIONS & EMOTES (FE-REPLICATED) ───────────────────────────────────
local function playEmote(name)
    local hum = getHumanoid(LP) if not hum then return end
    local entry = EMOTE_IDS[name]
    if not entry then return end
    if activeEmoteTrack then
        pcall(function() activeEmoteTrack:Stop() end)
        activeEmoteTrack = nil
    end
    local anim = Instance.new("Animation")
    anim.AnimationId = (hum.RigType == Enum.HumanoidRigType.R15) and entry.r15 or entry.r6
    local animator = hum:FindFirstChildOfClass("Animator") or hum
    local ok, track = pcall(function() return animator:LoadAnimation(anim) end)
    anim:Destroy()
    if ok and track then
        activeEmoteTrack = track
        track.Looped = true
        track:Play()
    end
end

Commands["emote"] = function(args)
    local key = args[1] and args[1]:lower() or "wave"
    playEmote(key)
end

Commands["dance"] = function(args)
    local n = tonumber(args[1]) or 1
    local name = (n == 2 and "dance2") or (n == 3 and "dance3") or "dance"
    playEmote(name)
end

Commands["undance"] = function()
    stopLoop("dance2")
    if activeEmoteTrack then
        pcall(function() activeEmoteTrack:Stop() end)
        activeEmoteTrack = nil
    end
end

Commands["tpose"] = function()
    startLoop("tpose", function()
        local hum = getHumanoid(LP)
        local anim = hum and hum:FindFirstChildOfClass("Animator")
        if anim then
            for _, tr in ipairs(anim:GetPlayingAnimationTracks()) do
                pcall(tr.Stop, tr, 0)
            end
        end
    end)
end
Commands["untpose"] = function() stopLoop("tpose") end

-- ─── CHAT / ANNOY / GAMES ──────────────────────────────────────────────────
Commands["say"]     = function(a) if #a > 0 then fireChat(table.concat(a, " ")) end end
Commands["chat"]    = Commands["say"]
Commands["shout"]   = function(a) if #a > 0 then fireChat(table.concat(a, " "):upper()) end end
Commands["whisper"] = function(a) local p = findPlayer(a[1]) local msg = table.concat(a, " ", 2) if p and msg ~= "" then fireChat("/w " .. p.Name .. " " .. msg) end end

Commands["spam"] = function(args)
    local n = math.clamp(tonumber(args[1]) or 5, 1, 20)
    local msg = table.concat(args, " ", 2)
    if msg == "" then msg = "." end
    for _ = 1, n do queueChat(msg) end
end

Commands["announce"] = function(args)
    local msg = table.concat(args, " ") if msg == "" then return end
    for _ = 1, 3 do queueChat(">>> " .. msg .. " <<<") end
end

Commands["mock"] = function(args)
    local msg = table.concat(args, " ") local out = ""
    for i = 1, #msg do local c = msg:sub(i, i) out = out .. (i % 2 == 0 and c:upper() or c:lower()) end
    fireChat(out)
end

Commands["reverse"] = function(args)
    local msg = table.concat(args, " ") if msg ~= "" then fireChat(msg:reverse()) end
end

Commands["clap"] = function(args)
    if #args > 0 then fireChat(table.concat(args, " 👏 ")) end
end

Commands["leet"] = function(args)
    local msg = table.concat(args, " ")
    local map = {a="4",e="3",i="1",o="0",s="5",t="7",A="4",E="3",I="1",O="0",S="5",T="7"}
    fireChat((msg:gsub(".", function(c) return map[c] or c end)))
end

Commands["mockery"] = function(args)
    local target = findPlayer(args[1]) if not target then return end
    stopLoop("mockery")
    local id = (loopId["mockery"] or 0) + 1
    loopId["mockery"] = id
    activeLoops["mockery"] = id
    local disconnect
    disconnect = hookAllChat(function(p, msg)
        if unloaded or activeLoops["mockery"] ~= id then
            if disconnect then disconnect() disconnect = nil end
            return
        end
        if p == target then
            local out = ""
            for i = 1, #msg do local c = msg:sub(i, i) out = out .. (i % 2 == 0 and c:upper() or c:lower()) end
            task.delay(0.3, function() queueChat(out) end)
        end
    end)
    loopMeta["mockery"] = {category = "chat", charBound = false, onStop = disconnect}
end
Commands["unmockery"] = function() stopLoop("mockery") end

Commands["uwu"] = function(args)
    local msg = table.concat(args, " ")
    msg = msg:gsub("[rl]", "w"):gsub("[RL]", "W"):gsub("n([aeiou])", "ny%1"):gsub("N([aeiou])", "Ny%1")
    fireChat(msg .. " uwu OwO")
end

Commands["rickroll"] = function()
    fireChat("Never gonna give you up, never gonna let you down, never gonna run around and desert you!")
end

Commands["copypasta"] = function(args)
    local key = args[1] and args[1]:lower() or nil
    local text = (key and copypastas[key]) or copypastas[copypastaKeys[math.random(#copypastaKeys)]]
    fireChat(bypassFilter(text))
end

Commands["listpastas"] = function()
    local page, pages = "", {}
    for _, k in ipairs(copypastaKeys) do
        local add = #page > 0 and (", " .. k) or k
        if #page + #add > 185 then table.insert(pages, page) page = k
        else page = page .. add end
    end
    if #page > 0 then table.insert(pages, page) end
    for _, p in ipairs(pages) do queueChat(p) end
end

Commands["countdown"] = function(args)
    local n = math.clamp(tonumber(args[1]) or 5, 1, 10)
    for i = n, 1, -1 do queueChat(tostring(i) .. "...") end
    queueChat("GO!")
end

Commands["fake"] = function(args)
    local target = findPlayer(args[1]) if not target then return end
    local msg = table.concat(args, " ", 2) if msg == "" then return end
    fakeLine(target.Name, msg)
end

Commands["warn"] = function(args)
    local target = findPlayer(args[1]) if not target then return end
    local reason = table.concat(args, " ", 2)
    reason = reason ~= "" and reason or "being themselves"
    fakeLine("[SYSTEM]", target.Name .. " has been warned. Reason: " .. reason)
end

Commands["ban_msg"] = function(args)
    local target = findPlayer(args[1]) if not target then return end
    local reason = table.concat(args, " ", 2)
    reason = reason ~= "" and reason or "violating community guidelines"
    fakeLine("[MODERATION]", target.Name .. " has been banned. Reason: " .. reason)
end

Commands["kick_msg"] = function(args)
    local target = findPlayer(args[1]) if not target then return end
    local reason = table.concat(args, " ", 2)
    reason = reason ~= "" and reason or "suspicious behavior"
    fakeLine("[MODERATION]", target.Name .. " has been kicked. Reason: " .. reason)
end

Commands["reward"] = function(args)
    local target = findPlayer(args[1]) if not target then return end
    local reason = table.concat(args, " ", 2)
    reason = reason ~= "" and reason or "being an outstanding community member"
    fakeLine("[REWARD]", target.Name .. " has earned 1000 Robux! Reason: " .. reason)
end

Commands["broadcast"] = function(args)
    local msg = table.concat(args, " ") if msg == "" then return end
    fakeLine("[SERVER BROADCAST]", msg, "📢")
end

Commands["system_msg"] = function(args)
    local msg = table.concat(args, " ") if msg == "" then return end
    fakeLine("[SYSTEM]", msg)
end

Commands["admin_msg"] = function(args)
    local target = findPlayer(args[1]) if not target then return end
    local msg = table.concat(args, " ", 2) if msg == "" then return end
    fakeLine("[ADMIN → " .. target.Name .. "]", msg)
end

Commands["impersonate"] = function(args)
    local target = findPlayer(args[1]) if not target then return end
    local msg = table.concat(args, " ", 2) if msg == "" then return end
    fakeLine(target.DisplayName .. " (" .. target.Name .. ")", msg)
end

Commands["roast"]      = function(args) local t = findPlayer(args[1]) local name = t and t.Name or "everyone" fireChat(name .. ", " .. roasts[math.random(#roasts)]) end
Commands["insult"]     = Commands["roast"]
Commands["compliment"] = function(args) local t = findPlayer(args[1]) local name = t and t.Name or "everyone" fireChat(name .. compliments[math.random(#compliments)]) end
Commands["expose"]     = function(args) local t = findPlayer(args[1]) local name = t and t.Name or "this person" fireChat("🚨 EXPOSE 🚨 " .. name .. exposes[math.random(#exposes)]) end
Commands["hype"]       = function(args) local t = findPlayer(args[1]) local name = t and t.Name or "everyone" fireChat(hypes[math.random(#hypes)]:format(name)) end
Commands["news"]       = function() fireChat("📰 " .. news_headlines[math.random(#news_headlines)]) end
Commands["greet"]      = function(args) local t = findPlayer(args[1]) local name = t and t.Name or "everyone" fireChat(greetings[math.random(#greetings)]:format(name)) end

Commands["haiku"] = function(args)
    local target = findPlayer(args[1]) local name = target and target.Name or "this server"
    local t = {
        string.format("%s walks alone / no one invited them here / server mourns the loss", name),
        string.format("there goes %s / tripping on flat terrain / classic moment there", name),
        string.format("%s has logged on / the entire server sighs / birds fly south early", name),
        string.format("why is %s / still here after all this time / god has abandoned us", name),
        string.format("legend of %s / arrived too late, flung too hard / respawning again", name),
    }
    fireChat(t[math.random(#t)])
end

Commands["rap"] = function(args)
    local target = findPlayer(args[1]) local name = target and target.Name or "everyone"
    local lines = {
        "yo it's " .. name .. " in the game /",
        "came in with a terrible username, what a shame /",
        "default spawn, no aim, still living in the tutorial zone /",
        "even the NPCs cringe when they see you on their phone.",
    }
    for _, l in ipairs(lines) do queueChat(l) end
end

Commands["trial"] = function(args)
    local target = findPlayer(args[1]) if not target then return end
    local crime = table.concat(args, " ", 2)
    if crime == "" then crime = crimes[math.random(#crimes)] end
    queueChat("⚖ TRIAL BEGINS ⚖")
    queueChat("The accused: " .. target.Name)
    queueChat("Crime: " .. crime)
    queueChat("Defend yourself, " .. target.Name .. ".")
    task.delay(10, function()
        queueChat("Time's up! Verdict: " .. (math.random(1, 2) == 1 and "GUILTY!" or "NOT GUILTY!"))
    end)
end

Commands["sentence"] = function(args)
    local target = findTarget(args[1]) if not target then return end
    local punishment = table.concat(args, " ", 2)
    if punishment == "" then punishment = punishments[math.random(#punishments)] end
    fireChat(target.Name .. " has been sentenced to: " .. punishment)
    task.delay(1, function()
        flingCore(target, flingVel(Vector3.new(math.random(-6, 6), 8, math.random(-6, 6))), 4)
    end)
end

Commands["question"] = function(args)
    local target = findPlayer(args[1]) local name = target and target.Name or "you"
    local qs = {
        "hey, " .. name .. " are you even real?", name .. ", what is your life?",
        "does " .. name .. "'s mom know they're doing this?", name .. ", do you need help?",
        "why is " .. name .. " like this? genuinely asking.", "someone explain " .. name .. " to me.",
        name .. " are you okay? be honest.",
    }
    for _, q in ipairs(qs) do queueChat(q) end
end

Commands["agree"] = function(args)
    local name = findPlayer(args[1]) and findPlayer(args[1]).Name or "that"
    for _ = 1, 4 do queueChat("yes " .. name .. " yes yes yes yes YES") end
end

Commands["disagree"] = function(args)
    local name = findPlayer(args[1]) and findPlayer(args[1]).Name or "that"
    for _ = 1, 4 do queueChat("no. no. NO. absolutely not " .. name .. ". NO.") end
end

Commands["8ball"] = function(args)
    local q = table.concat(args, " ")
    local ans = eightBallAnswers[math.random(#eightBallAnswers)]
    fireChat((q ~= "" and ("🎱 " .. q .. " -> ") or "🎱 ") .. ans)
end

Commands["roll"] = function(args)
    local maxN = math.clamp(tonumber(args[1]) or 100, 2, 1000000)
    fireChat("🎲 Rolled " .. math.random(1, maxN) .. " (1-" .. maxN .. ")")
end

Commands["coinflip"] = function()
    fireChat("🪙 " .. (math.random(1, 2) == 1 and "HEADS" or "TAILS"))
end

Commands["rate"] = function(args)
    local t = findPlayer(args[1]) local name = t and t.Name or "this server"
    local score = math.random(0, 10)
    fireChat(string.format("⭐ Rating %s: %d/10", name, score))
end

Commands["ship"] = function(args)
    local p1 = findPlayer(args[1]) local p2 = findPlayer(args[2])
    local n1 = p1 and p1.Name or (args[1] or "Player1")
    local n2 = p2 and p2.Name or (args[2] or "Player2")
    fireChat(string.format("💘 %s + %s = %d%% match", n1, n2, math.random(0, 100)))
end

Commands["bounty"] = function(args)
    local target = findPlayer(args[1]) if not target then return end
    local amt = math.random(5, 500) * 100
    fakeLine("[BOUNTY BOARD]", target.Name .. " now has a " .. amt .. " Robux bounty! Eliminate at will.")
end

Commands["roulette"] = function()
    local pool = {}
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= LP and not isWhitelisted(p) then table.insert(pool, p) end
    end
    if #pool == 0 then fireChat("[roulette] no eligible targets") return end
    local pick = pool[math.random(#pool)]
    queueChat("🔫 FLING ROULETTE SPINNING...")
    task.delay(2.5, function()
        queueChat("💀 The chamber landed on: " .. pick.Name .. "!")
        task.delay(0.5, function() spinlaunchCore(pick) end)
    end)
end

Commands["trivia"] = function()
    local item = triviaQuestions[math.random(#triviaQuestions)]
    queueChat("❓ TRIVIA (15s): " .. item.q)
    local solved = false
    local disconnect
    disconnect = hookAllChat(function(p, msg)
        if solved then return end
        local lower = msg:lower():match("^%s*(.-)%s*$")
        for _, ans in ipairs(item.a) do
            if lower == ans or lower:find(ans, 1, true) then
                solved = true
                if disconnect then disconnect() end
                queueChat("🏆 " .. p.Name .. " got it right! Answer: " .. item.a[1])
                return
            end
        end
    end)
    task.delay(15, function()
        if not solved then
            if disconnect then disconnect() end
            queueChat("⏰ Time's up! Answer was: " .. item.a[1])
        end
    end)
end

Commands["mathquiz"] = function()
    local a, b = math.random(12, 99), math.random(7, 45)
    local ans = tostring(a + b)
    queueChat(string.format("🧮 MATH QUIZ (12s): What is %d + %d?", a, b))
    local solved = false
    local disconnect
    disconnect = hookAllChat(function(p, msg)
        if solved then return end
        if msg:match("^%s*(.-)%s*$") == ans then
            solved = true
            if disconnect then disconnect() end
            queueChat("🏆 " .. p.Name .. " wins! (" .. ans .. ")")
        end
    end)
    task.delay(12, function()
        if not solved then
            if disconnect then disconnect() end
            queueChat("⏰ Time's up! Answer was: " .. ans)
        end
    end)
end

Commands["poll"] = function(args)
    local question = table.concat(args, " ") if question == "" then return end
    queueChat("📊 POLL (12s): " .. question .. " | Say 'yes' or 'no'")
    local votesYes, votesNo = 0, 0
    local voted = {}
    local closed = false
    local disconnect
    disconnect = hookAllChat(function(p, msg)
        if closed or voted[p.UserId] then return end
        local m = msg:lower():match("^%s*(.-)%s*$")
        if m == "yes" then
            voted[p.UserId] = true votesYes = votesYes + 1
        elseif m == "no" then
            voted[p.UserId] = true votesNo = votesNo + 1
        end
    end)
    task.delay(12, function()
        closed = true
        if disconnect then disconnect() end
        local winner = (votesYes > votesNo and "Yes") or (votesNo > votesYes and "No") or "Tie"
        queueChat(string.format("📊 Poll ended! Yes: %d | No: %d | Winner: %s", votesYes, votesNo, winner))
    end)
end

Commands["vote"] = function(args)
    local full = table.concat(args, " ") local parts = full:split(",")
    local opt1 = (parts[1] and parts[1]:match("^%s*(.-)%s*$")) or "yes"
    local opt2 = (parts[2] and parts[2]:match("^%s*(.-)%s*$")) or "no"
    queueChat("🗳 VOTE (12s): " .. opt1 .. " vs " .. opt2 .. " | Say 'one' or 'two'")
    local v1, v2 = 0, 0
    local voted = {}
    local closed = false
    local disconnect
    disconnect = hookAllChat(function(p, msg)
        if closed or voted[p.UserId] then return end
        local m = msg:lower():match("^%s*(.-)%s*$")
        if m == "one" or m == "1" then
            voted[p.UserId] = true v1 = v1 + 1
        elseif m == "two" or m == "2" then
            voted[p.UserId] = true v2 = v2 + 1
        end
    end)
    task.delay(12, function()
        closed = true
        if disconnect then disconnect() end
        local winner = (v1 > v2 and opt1) or (v2 > v1 and opt2) or "Tie"
        queueChat(string.format("🗳 Results: %s=%d | %s=%d | Winner: %s", opt1, v1, opt2, v2, winner))
    end)
end

Commands["chatauto"] = function(args)
    local interval = math.clamp(tonumber(args[1]) or 12, 4, 120)
    startLoop("chatauto", function()
        local pool = {
            fakemsgs[math.random(#fakemsgs)],
            news_headlines[math.random(#news_headlines)],
            taunt_lines[math.random(#taunt_lines)],
        }
        queueChat(pool[math.random(#pool)])
    end, {category = "chat", charBound = false, interval = interval})
end
Commands["unchatauto"] = function() stopLoop("chatauto") end

local function startChatMonitor(loopName, targetPlayer, formatter)
    stopLoop(loopName)
    local id = (loopId[loopName] or 0) + 1
    loopId[loopName] = id
    activeLoops[loopName] = id
    local disconnect
    disconnect = hookAllChat(function(p, msg)
        if unloaded or activeLoops[loopName] ~= id then
            if disconnect then disconnect() disconnect = nil end
            return
        end
        if (targetPlayer == nil and p ~= LP) or (targetPlayer ~= nil and p == targetPlayer) then
            formatter(p, msg)
        end
    end)
    loopMeta[loopName] = {category = "chat", charBound = false, onStop = disconnect}
end

Commands["mimic"] = function(args)
    local target = findPlayer(args[1]) if not target or target == LP then return end
    startChatMonitor("mimic", target, function(_, msg)
        task.delay(0.3, function() queueChat(msg) end)
    end)
end
Commands["unmimic"] = function() stopLoop("mimic") end

Commands["echo"] = function(args)
    local target = findPlayer(args[1]) if not target or target == LP then return end
    startChatMonitor("echo", target, function(p, msg)
        task.delay(0.2, function() fakeLine(p.Name, msg, "echo:") end)
    end)
end
Commands["unecho"] = function() stopLoop("echo") end

Commands["echo_all"] = function()
    startChatMonitor("echo_all", nil, function(p, msg)
        task.delay(0.3, function() fakeLine(p.Name, msg, ">>") end)
    end)
end
Commands["unecho_all"] = function() stopLoop("echo_all") end

Commands["silence"] = function(args)
    local target = findPlayer(args[1]) if not target or target == LP then return end
    startChatMonitor("silence", target, function(p)
        task.delay(0.15, function() fakeLine(p.Name, "[SILENCED]", "⛔") end)
    end)
end
Commands["unsilence"] = function() stopLoop("silence") end

Commands["stopmimic"] = function()
    stopLoop("mimic") stopLoop("echo") stopLoop("echo_all") stopLoop("silence") stopLoop("mockery")
end

-- ─── INFO / SPY ────────────────────────────────────────────────────────────
Commands["pos"]    = function() local root = getRoot(LP) if root then local p = root.Position fireChat(string.format("pos: %.1f, %.1f, %.1f", p.X, p.Y, p.Z)) end end
Commands["coords"] = Commands["pos"]
Commands["count"]  = function() fireChat("players: " .. #Players:GetPlayers()) end
Commands["players"]= function() local names = {} for _, p in ipairs(Players:GetPlayers()) do table.insert(names, p.Name) end fireChat(table.concat(names, ", ")) end

Commands["find"] = function(args)
    local target = findPlayer(args[1]) if not target then return end
    local root = getRoot(target)
    if root then local p = root.Position fireChat(string.format("%s: %.1f, %.1f, %.1f", target.Name, p.X, p.Y, p.Z)) end
end

Commands["dist"] = function(args)
    local target = findPlayer(args[1]) if not target then return end
    local root = getRoot(LP) local tRoot = getRoot(target)
    if root and tRoot then
        fireChat(string.format("dist to %s: %.1f studs", target.Name, (root.Position - tRoot.Position).Magnitude))
    end
end

Commands["info"] = function(args)
    local target = findPlayer(args[1]) or LP
    fireChat(string.format("%s | id: %d | age: %dd", target.Name, target.UserId, target.AccountAge))
end

Commands["serverinfo"] = function()
    fireChat(string.format("job: %s | place: %d | %d/%d", game.JobId:sub(1, 8), game.PlaceId, #Players:GetPlayers(), Players.MaxPlayers))
end

Commands["time"] = function() fireChat("time: " .. tostring(Lighting and Lighting.TimeOfDay or "?")) end
Commands["fps"]  = function() local dt = RunService.RenderStepped:Wait() fireChat(string.format("fps: %.1f", 1 / math.max(dt, 0.001))) end

Commands["statecheck"] = function()
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= LP then
            local root = getRoot(p)
            if root then
                local pos = root.Position
                queueChat(string.format("%s: %.0f,%.0f,%.0f", p.Name, pos.X, pos.Y, pos.Z))
            end
        end
    end
end

Commands["spy"] = function(args)
    local target = findPlayer(args[1]) if not target then return end
    local lastPos = nil
    startLoop("spy", function()
        local tRoot = getRoot(target)
        if tRoot then
            local p = tRoot.Position
            local speed = lastPos and (p - lastPos).Magnitude / 5 or 0
            lastPos = p
            queueChat(string.format("[spy:%s] %.0f,%.0f,%.0f spd:%.1f", target.Name, p.X, p.Y, p.Z, speed))
        end
    end, {category = "utility", charBound = false, interval = 5})
end
Commands["unspy"] = function() stopLoop("spy") end

Commands["alert_on"] = function(args)
    local target = findPlayer(args[1]) local radius = tonumber(args[2]) or 10
    if not target then return end
    local alerted = {}
    startLoop("alert", function()
        local tRoot = getRoot(target) if not tRoot then return end
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LP and p ~= target then
                local pRoot = getRoot(p)
                if pRoot then
                    local dist = (pRoot.Position - tRoot.Position).Magnitude
                    local wasClose = alerted[p.UserId] or false
                    if dist < radius and not wasClose then
                        alerted[p.UserId] = true
                        fireChat(string.format("[ALERT] %s is near %s (%.0f studs)", target.Name, p.Name, dist))
                    elseif dist >= radius then
                        alerted[p.UserId] = false
                    end
                end
            end
        end
    end, {category = "utility", charBound = false, interval = 0.2})
end
Commands["alert_off"] = function() stopLoop("alert") end

Commands["track"] = function(args)
    local target = findPlayer(args[1]) if not target then return end
    startLoop("track", function()
        local root = getRoot(target)
        if root then
            local p = root.Position
            fireChat(string.format("[%s] %.1f %.1f %.1f", target.Name, p.X, p.Y, p.Z))
        end
    end, {category = "utility", charBound = false, interval = 3})
end
Commands["untrack"] = function() stopLoop("track") end

-- ─── COMBAT / HEALTH ───────────────────────────────────────────────────────
Commands["kill"] = function() local hum = getHumanoid(LP) if hum then hum.Health = 0 end end
Commands["heal"] = function() local hum = getHumanoid(LP) if hum then hum.Health = hum.MaxHealth end end

Commands["godmode"] = function()
    startLoop("godmode", function()
        local hum = getHumanoid(LP)
        if hum and hum.Health < hum.MaxHealth then hum.Health = hum.MaxHealth end
    end, {category = "utility", charBound = false})
end
Commands["ungodmode"] = function() stopLoop("godmode") end

-- ─── TOOLS (FE-COMPLIANT) ──────────────────────────────────────────────────
Commands["equip"] = function(args)
    local bp = LP:FindFirstChildOfClass("Backpack")
    local hum = getHumanoid(LP)
    if not bp or not hum then return end
    local slot = tonumber(args[1])
    local tool
    if slot then
        tool = bp:GetChildren()[slot]
    else
        local query = args[1] and args[1]:lower() or ""
        for _, t in ipairs(bp:GetChildren()) do
            if t:IsA("Tool") and t.Name:lower():find(query, 1, true) then tool = t break end
        end
    end
    if tool and tool:IsA("Tool") then pcall(hum.EquipTool, hum, tool) end
end

local function feDropTool(tool)
    if not tool or not tool:IsA("Tool") or not tool.CanBeDropped then return false end
    local char = LP.Character
    local hum = getHumanoid(LP)
    if not char or not hum then return false end
    if tool.Parent ~= char then
        pcall(hum.EquipTool, hum, tool)
        task.wait(0.08)
    end
    if tool.Parent == char then
        tool.Parent = workspace
        return true
    end
    return false
end

Commands["droptool"] = function()
    local char = LP.Character if not char then return end
    local tool = char:FindFirstChildOfClass("Tool")
    if tool then feDropTool(tool) end
end

Commands["dropall"] = function()
    task.spawn(function()
        local bp = LP:FindFirstChildOfClass("Backpack")
        local list = {}
        if LP.Character then
            for _, t in ipairs(LP.Character:GetChildren()) do
                if t:IsA("Tool") then table.insert(list, t) end
            end
        end
        if bp then
            for _, t in ipairs(bp:GetChildren()) do
                if t:IsA("Tool") then table.insert(list, t) end
            end
        end
        for _, t in ipairs(list) do feDropTool(t) end
    end)
end

Commands["usetool"] = function()
    local char = LP.Character if not char then return end
    local tool = char:FindFirstChildOfClass("Tool")
    if tool then pcall(tool.Activate, tool) end
end

Commands["holster"] = function()
    local hum = getHumanoid(LP) if hum then pcall(hum.UnequipTools, hum) end
end

-- ─── SERVER HOP ────────────────────────────────────────────────────────────
Commands["rejoin"] = function()
    pcall(TeleportService.TeleportToPlaceInstance, TeleportService, game.PlaceId, game.JobId, LP)
end

local function doServerHop(mode)
    if not fnHttpGet then
        pcall(TeleportService.Teleport, TeleportService, game.PlaceId, LP)
        return
    end
    local sort = (mode == "low" or mode == "min") and "Asc" or "Desc"
    local url = "https://games.roblox.com/v1/games/" .. game.PlaceId .. "/servers/Public?sortOrder=" .. sort .. "&limit=50"
    local ok, raw = pcall(fnHttpGet, url)
    local ok2, result = pcall(function() return ok and HttpService:JSONDecode(raw) end)
    if ok2 and result and result.data then
        local candidates = {}
        for _, srv in ipairs(result.data) do
            if srv.id ~= game.JobId and (srv.playing or 0) < (srv.maxPlayers or 1) then
                table.insert(candidates, srv.id)
            end
        end
        if #candidates > 0 then
            local pick = (mode == "low" or mode == "min") and candidates[1] or candidates[math.random(#candidates)]
            pcall(TeleportService.TeleportToPlaceInstance, TeleportService, game.PlaceId, pick, LP)
            return
        end
    end
    pcall(TeleportService.Teleport, TeleportService, game.PlaceId, LP)
end

Commands["hop"] = function() doServerHop("random") end
Commands["serverhop"] = function(args) doServerHop(args[1] and args[1]:lower() or "random") end

-- ─── AUTOMATION ────────────────────────────────────────────────────────────
Commands["delay"] = function(args)
    local secs = math.max(0, tonumber(args[1]) or 1)
    local cmdName = args[2] if not cmdName then return end
    local subArgs = {} for i = 3, #args do subArgs[i - 2] = args[i] end
    task.delay(secs, function()
        if unloaded then return end
        local handler = Commands[cmdName:lower()]
        if handler then pcall(handler, subArgs) end
    end)
end

Commands["repeat"] = function(args)
    local n = math.clamp(tonumber(args[1]) or 3, 1, 50)
    local cmdName = args[2] if not cmdName then return end
    local subArgs = {} for i = 3, #args do subArgs[i - 2] = args[i] end
    task.spawn(function()
        for _ = 1, n do
            if unloaded then break end
            local handler = Commands[cmdName:lower()]
            if handler then pcall(handler, subArgs) end
            task.wait(0.4)
        end
    end)
end

Commands["loop"] = function(args)
    local interval = math.max(0.2, tonumber(args[1]) or 2)
    local cmdName = args[2] if not cmdName then return end
    local subArgs = {} for i = 3, #args do subArgs[i - 2] = args[i] end
    userLoopCount = userLoopCount + 1
    local id = userLoopCount
    userLoopId[id] = true
    task.spawn(function()
        while not unloaded and userLoopId[id] do
            local handler = Commands[cmdName:lower()]
            if handler then pcall(handler, subArgs) end
            task.wait(interval)
        end
    end)
    fireChat("[loop #" .. id .. " started]")
end

Commands["stoploop"] = function(args)
    local id = tonumber(args[1])
    if id then
        userLoopId[id] = nil
        fireChat("[loop #" .. id .. " stopped]")
    else
        for k in pairs(userLoopId) do userLoopId[k] = nil end
        fireChat("[all user loops stopped]")
    end
end

Commands["macro"] = function(args)
    local full = table.concat(args, " ")
    local parts = full:split("|")
    task.spawn(function()
        for _, part in ipairs(parts) do
            if unloaded then break end
            part = part:match("^%s*(.-)%s*$")
            if part ~= "" then
                local tokens = {}
                for tok in part:gmatch("%S+") do table.insert(tokens, tok) end
                if #tokens > 0 then
                    local cmd2 = tokens[1]:lower()
                    local sArgs = {}
                    for i = 2, #tokens do sArgs[i - 1] = tokens[i] end
                    local h = Commands[cmd2]
                    if h then pcall(h, sArgs) end
                end
            end
            task.wait(0.3)
        end
    end)
end

-- ─── LOCAL CONTROL GUI (OPT-IN / TOGGLEABLE) ───────────────────────────────
local function destroyGui()
    if guiRoot then
        pcall(function() guiRoot:Destroy() end)
        guiRoot = nil
    end
end

local function createGui()
    destroyGui()
    local parent = (fnGetHui and fnGetHui()) or CoreGui or LP:FindFirstChildOfClass("PlayerGui")
    if not parent then return end

    local sg = Instance.new("ScreenGui")
    sg.Name = HttpService:GenerateGUID(false)
    sg.ResetOnSpawn = false
    pcall(function() sg.Parent = parent end)
    if not sg.Parent then sg:Destroy() return end
    guiRoot = sg

    local frame = Instance.new("Frame")
    frame.Size = UDim2.new(0, 320, 0, 74)
    frame.Position = UDim2.new(0.5, -160, 0, 18)
    frame.BackgroundColor3 = Color3.fromRGB(22, 24, 30)
    frame.BorderSizePixel = 0
    frame.Active = true
    frame.Draggable = true
    frame.Parent = sg

    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(0, 8)
    corner.Parent = frame

    local title = Instance.new("TextLabel")
    title.Size = UDim2.new(1, -16, 0, 22)
    title.Position = UDim2.new(0, 8, 0, 4)
    title.BackgroundTransparency = 1
    title.TextXAlignment = Enum.TextXAlignment.Left
    title.Font = Enum.Font.GothamBold
    title.TextSize = 12
    title.TextColor3 = Color3.fromRGB(210, 220, 240)
    title.Text = string.format("Control Bar | Bot %d/%d | Prefix: %s", BOT_INDEX, MAX_BOTS, PREFIX)
    title.Parent = frame

    local box = Instance.new("TextBox")
    box.Size = UDim2.new(1, -16, 0, 32)
    box.Position = UDim2.new(0, 8, 0, 32)
    box.BackgroundColor3 = Color3.fromRGB(34, 38, 48)
    box.BorderSizePixel = 0
    box.Font = Enum.Font.Code
    box.TextSize = 13
    box.TextColor3 = Color3.fromRGB(240, 240, 240)
    box.PlaceholderText = "Enter command (e.g. " .. PREFIX .. "orbit target)"
    box.Text = ""
    box.ClearTextOnFocus = false
    box.Parent = frame

    local boxCorner = Instance.new("UICorner")
    boxCorner.CornerRadius = UDim.new(0, 6)
    boxCorner.Parent = box

    box.FocusLost:Connect(function(enterPressed)
        if enterPressed and box.Text ~= "" then
            local cmdText = box.Text
            if cmdText:sub(1, #PREFIX) ~= PREFIX then
                cmdText = PREFIX .. cmdText
            end
            box.Text = ""
            parseAndExecute(cmdText, LP)
        end
    end)
end

Commands["gui"] = function() createGui() end
Commands["ungui"] = function() destroyGui() end

-- ─── STATE / HELP / MISC ───────────────────────────────────────────────────
Commands["status"] = function()
    local flags = {}
    for name in pairs(activeLoops) do
        table.insert(flags, name)
    end
    table.sort(flags)
    if next(userLoopId) then table.insert(flags, "user_loops") end
    if next(blacklist) then table.insert(flags, "kos") end
    fireChat("[status] " .. (#flags > 0 and table.concat(flags, " | ") or "idle"))
end

Commands["reset"] = function()
    stopAllLoops(true)
    for k in pairs(userLoopId) do userLoopId[k] = nil end
    blacklist = {}
    clearChatQueue()
    Commands["unfreeze"]()
    Commands["undance"]()
    workspace.Gravity = DEFAULT_GRAV
    fireChat("[reset] all clear")
end

Commands["stopall"] = function()
    stopAllLoops(true)
    for k in pairs(userLoopId) do userLoopId[k] = nil end
    blacklist = {}
    clearChatQueue()
    Commands["undance"]()
    fireChat("[stopall] everything halted")
end

Commands["unload"] = function()
    if unloaded then return end
    stopAllLoops(true)
    for k in pairs(userLoopId) do userLoopId[k] = nil end
    clearChatQueue()
    Commands["unfreeze"]()
    Commands["undance"]()
    workspace.Gravity = DEFAULT_GRAV
    destroyGui()
    unloaded = true
    for _, conn in ipairs(connections) do
        pcall(function() conn:Disconnect() end)
    end
    connections = {}
    env.__BOT_CTRL_CLEANUP = nil
    notifyLocal("BotControl", "Unloaded cleanly")
end

env.__BOT_CTRL_CLEANUP = Commands["unload"]

Commands["version"] = function()
    local n = 0 for _ in pairs(Commands) do n = n + 1 end
    fireChat(string.format("BotControl v10 | %d cmds | bot %d/%d | %scmds | %shelp",
        n, BOT_INDEX, MAX_BOTS, PREFIX, PREFIX))
end

local HELP_CATEGORIES = {
    bot     = "setid, setmax, botinfo, bot [i/all] [cmd], addmaster, removemaster, masters, whitelist, blacklist/kos, prefix, stealth, ping, gui",
    move    = "tp, goto, tptome, follow, stalk, ghost, puppet, line, vformation, stack, swarm, orbit, circle, encircle, patrol, stare, face_all, spin, helicopter, bounce, dance2, fly, cwalk, ws, jh, noclip, swim, gravity, stop",
    fling   = "fling, skyfling, voidfling, spinlaunch, megafling, slap, uppercut, meteor, bowling, snipe, karma, catapult, chain, combo, execute, assassinate, pummel, juggle, relentless, volley, orbitfling, tripwire, pingpong, counterfling, orbital, yeet, flingall, massfling, nuke, massacre",
    defend  = "protect, guardian, bodyguard, autoprotect, shield, intercept, no_move, mineguard, lockdown, tether, barrier, antifling, antivoid, antisit, revenge",
    troll   = "above, below, headsit, backpack, carpet, bang, worm, surrogate, mirror, distract, creep, camo, poltergeist, paranoia, mine, blackhole, shockwave, explosion, tornado, tornado2, mayhem, overload, chaos, bamboozle, duel, tag, grief, rush, bringall, tpall, drag, steal, seizure, haunt, bump, block, troll",
    chat    = "say, shout, whisper, spam, announce, mock, mockery, reverse, clap, leet, uwu, rickroll, copypasta, listpastas, countdown, fake, warn, ban_msg, kick_msg, reward, broadcast, system_msg, admin_msg, impersonate, roast, compliment, haiku, rap, trial, sentence, expose, hype, news, greet, question, agree, disagree, 8ball, roll, coinflip, rate, ship, bounty, roulette, trivia, mathquiz, poll, vote, chatauto, mimic, echo, echo_all, silence",
    util    = "pos, find, dist, count, players, info, serverinfo, time, fps, statecheck, spy, alert_on, track, kill, heal, godmode, equip, droptool, dropall, usetool, holster, emote, dance, tpose, rejoin, hop, serverhop, delay, repeat, loop, stoploop, macro, status, reset, stopall, unload",
}

Commands["help"] = function(args)
    local q = args[1] and args[1]:lower() or nil
    if not q then
        local cats = {}
        for k in pairs(HELP_CATEGORIES) do table.insert(cats, k) end
        table.sort(cats)
        fireChat("[help] categories: " .. table.concat(cats, ", ") .. " | use " .. PREFIX .. "help [category]")
        return
    end
    if HELP_CATEGORIES[q] then
        local text = "[" .. q .. "] " .. HELP_CATEGORIES[q]
        while #text > 0 do
            queueChat(text:sub(1, 185))
            text = text:sub(186)
        end
    elseif Commands[q] then
        fireChat("[help] '" .. PREFIX .. q .. "' exists. Use " .. PREFIX .. "cmds for signatures.")
    else
        fireChat("[help] unknown topic '" .. q .. "'")
    end
end

-- ══════════════════════════════════════════════════════════════════
--  !cmds
-- ══════════════════════════════════════════════════════════════════
local CMD_SIGNATURES = {
    "setid [n]","setmax [n]","botinfo","bot [i/all] [cmd]","ping","prefix [p]","stealth [on/off]",
    "addmaster [plr]","removemaster [plr]","masters","whitelist [plr]","unwhitelist [plr]","whitelist_list",
    "blacklist [plr]","unblacklist [plr]","kos [plr]","unkos [plr]","kos_list",
    "tp [plr]","goto [x] [y] [z]","tptome","follow [plr]","unfollow","stalk [plr]","unstalk",
    "ghost [plr]","unghost","puppet","unpuppet","line [plr?] [sp]","unline","vformation [plr?] [sp]","unvformation",
    "stack [plr]","unstack","swarm [plr]","unswarm","orbit [plr] [rad]","unorbit","circle [plr] [rad]","uncircle",
    "encircle [plr]","unencircle","patrol [p1] [p2]","unpatrol","stare [plr]","unstare","face_all","unface_all",
    "spin [spd]","unspin","helicopter [spd]","unhelicopter","bounce","unbounce","dance2","undance2",
    "freeze","unfreeze","ws [spd]","jh [h]","cwalk [spd]","uncwalk","fly [spd]","unfly","jump","sit","trip",
    "swim","unswim","gravity [n]","resetgrav","noclip","unnoclip","stop","nearest","farthest",
    "antifling","unantifling","antivoid","unantivoid","antisit","unantisit","revenge","unrevenge",
    "above [plr] [h]","unabove","below [plr] [d]","unbelow","headsit [plr]","unheadsit",
    "backpack [plr]","unbackpack","carpet [plr]","uncarpet","bang [plr]","unbang","worm","unworm",
    "surrogate [plr]","unsurrogate","mirror [plr]","unmirror","distract [plr]","undistract",
    "creep [plr]","uncreep","camo [plr]","uncamo","poltergeist","unpoltergeist","paranoia [plr]","unparanoia",
    "anchor","unanchor","levitate [h]","unlevitate","rocket [pwr]","unrocket","chill","unchill",
    "checkpoint","save_pos [name]","load_pos [name]","autoreturn [dist]","unautoreturn","mine [plr?]","unmine",
    "fling [plr]","skyfling [plr]","voidfling [plr]","spinlaunch [plr]","megafling [plr]","slap [plr]",
    "uppercut [plr]","meteor [plr]","bowling","snipe [plr]","karma [plr]","catapult [plr] [dir]",
    "chain [plr]","combo [plr]","execute [plr]","assassinate [plr]","pummel [plr]",
    "juggle [plr]","unjuggle","relentless [plr]","unrelentless","volley [plr]","unvolley",
    "orbitfling [plr]","unorbitfling","tripwire [plr]","untripwire","pingpong [p1] [p2]","unpingpong",
    "counterfling [plr]","uncounterfling","orbital [plr]","yeet [plr]","flingme",
    "flingall","massfling","flingbomb","nuke","massacre",
    "protect [plr] [rad]","unprotect","guardian [plr] [rad]","unguardian","bodyguard [plr?] [rad]","unbodyguard",
    "autoprotect [rad]","unautoprotect","shield [plr]","unshield","intercept [atk] [vic]","unintercept",
    "no_move [plr]","unno_move","mineguard [rad]","unmineguard","lockdown [rad]","unlockdown",
    "tether [plr] [dist]","untether","barrier [p1] [p2]","unbarrier",
    "blackhole [rad]","unblackhole","shockwave [rad]","explosion [rad]","tornado [rad]","untornado",
    "tornado2 [plr]","untornado2","mayhem","overload","chaos","unchaos","bamboozle [plr]","duel [plr]",
    "tag [plr]","taunt [plr?]","grief [plr]","grief_all","rush [plr]","unrush","murder [plr]","obliterate [plr]",
    "scatter","bringall","tpall [plr]","drag [plr]","undrag","steal [plr]","unsteal",
    "seizure [plr?]","unseizure","haunt [plr]","unhaunt","bump [plr]","unbump","block [plr]","unblock",
    "ragdoll [n]","troll","emote [name]","dance [1-3]","undance","tpose","untpose",
    "say [msg]","shout [msg]","whisper [plr] [msg]","spam [n] [msg]","announce [msg]",
    "mock [msg]","mockery [plr]","unmockery","reverse [msg]","clap [msg]","leet [msg]","uwu [msg]","rickroll",
    "copypasta [name]","listpastas","countdown [n]","fake [plr] [msg]","warn [plr] [rsn]",
    "ban_msg [plr] [rsn]","kick_msg [plr] [rsn]","reward [plr] [rsn]","broadcast [msg]",
    "system_msg [msg]","admin_msg [plr] [msg]","impersonate [plr] [msg]",
    "roast [plr]","compliment [plr]","haiku [plr]","rap [plr]","trial [plr] [crime?]",
    "sentence [plr] [pun?]","expose [plr]","hype [plr]","news","greet [plr]","question [plr]",
    "agree [plr]","disagree [plr]","8ball [q]","roll [max]","coinflip","rate [plr?]","ship [p1] [p2]",
    "bounty [plr]","roulette","trivia","mathquiz","poll [q]","vote [o1,o2]","chatauto [sec]","unchatauto",
    "mimic [plr]","unmimic","echo [plr]","unecho","echo_all","unecho_all","silence [plr]","unsilence","stopmimic",
    "pos","coords","find [plr]","dist [plr]","count","players","info [plr?]","serverinfo","time","fps",
    "statecheck","spy [plr]","unspy","alert_on [plr] [rad]","alert_off","track [plr]","untrack",
    "kill","heal","godmode","ungodmode","equip [slot/name]","droptool","dropall","usetool","holster",
    "rejoin","hop","serverhop [low/random]","delay [s] [cmd]","repeat [n] [cmd]","loop [s] [cmd]","stoploop [id?]",
    "macro [c1|c2]","gui","ungui","status","reset","stopall","unload","version","help [cat]","cmds",
}

Commands["cmds"] = function()
    local pages = {}
    local current = ""
    for _, sig in ipairs(CMD_SIGNATURES) do
        local item = PREFIX .. sig
        local sep = #current > 0 and "  " or ""
        if #current + #sep + #item > 188 then
            table.insert(pages, current)
            current = item
        else
            current = current .. sep .. item
        end
    end
    if #current > 0 then table.insert(pages, current) end
    queueChat(string.format("[cmds] %d signatures in %d msgs", #CMD_SIGNATURES, #pages))
    for _, page in ipairs(pages) do queueChat(page) end
end

-- ══════════════════════════════════════════════════════════════════
--  PARSER & MULTI-BOT ROUTER
-- ══════════════════════════════════════════════════════════════════
parseAndExecute = function(message, sender)
    if unloaded or not sender or not isMaster(sender) then return end
    if type(message) ~= "string" or message:sub(1, #PREFIX) ~= PREFIX then return end

    local body = message:sub(#PREFIX + 1):match("^%s*(.-)%s*$")
    local tokens = {}
    for tok in body:gmatch("%S+") do table.insert(tokens, tok) end
    if #tokens == 0 then return end

    local cmd = tokens[1]:lower()
    local args = {}
    for i = 2, #tokens do args[i - 1] = tokens[i] end

    -- Multi-bot selector: !bot <index|all> <actual_cmd> [args...]
    if cmd == "bot" and #args >= 2 then
        local targetIdx = args[1]:lower()
        if targetIdx ~= "all" and tonumber(targetIdx) ~= BOT_INDEX then
            return
        end
        cmd = args[2]:lower()
        local shifted = {}
        for i = 3, #args do shifted[i - 2] = args[i] end
        args = shifted
    end

    local handler = Commands[cmd]
    if handler then
        currentSender = sender
        pcall(handler, args)
        currentSender = nil
    end
end

-- ══════════════════════════════════════════════════════════════════
--  GLOBAL CHAT LISTENERS (DEDUPLICATED LEGACY + TEXTCHATSERVICE)
-- ══════════════════════════════════════════════════════════════════
local function onPlayerChat(player, msg)
    if unloaded or not player or type(msg) ~= "string" then return end
    if not isMaster(player) then return end
    local now = tick()
    local dedupKey = tostring(player.UserId) .. ":" .. msg
    local prev = recentChatDedup[dedupKey]
    if prev and (now - prev) < 0.45 then return end
    recentChatDedup[dedupKey] = now
    -- Prune stale dedup entries periodically
    if math.random(1, 20) == 1 then
        for k, ts in pairs(recentChatDedup) do
            if (now - ts) > 3 then recentChatDedup[k] = nil end
        end
    end
    parseAndExecute(msg, player)
end

for _, p in ipairs(Players:GetPlayers()) do
    trackConn(p.Chatted:Connect(function(msg) onPlayerChat(p, msg) end))
end
trackConn(Players.PlayerAdded:Connect(function(p)
    trackConn(p.Chatted:Connect(function(msg) onPlayerChat(p, msg) end))
end))

if TextChatService then
    pcall(function()
        trackConn(TextChatService.MessageReceived:Connect(function(tcm)
            if tcm and tcm.TextSource then
                local p = Players:GetPlayerByUserId(tcm.TextSource.UserId)
                if p then onPlayerChat(p, tcm.Text) end
            end
        end))
    end)
end

trackConn(LP.CharacterAdded:Connect(function()
    if unloaded then return end
    local toStop = {}
    for name, meta in pairs(loopMeta) do
        if meta.charBound then table.insert(toStop, name) end
    end
    for _, name in ipairs(toStop) do stopLoop(name) end
    noclipSaved = {}
    activeEmoteTrack = nil
end))

-- Keybind RightControl toggles control bar locally
if UserInputService then
    trackConn(UserInputService.InputBegan:Connect(function(input, gp)
        if gp or unloaded then return end
        if input.KeyCode == Enum.KeyCode.RightControl then
            if guiRoot then destroyGui() else createGui() end
        end
    end))
end

if ENABLE_GUI then
    createGui()
end

local cmdCount = 0
for _ in pairs(Commands) do cmdCount = cmdCount + 1 end
notifyLocal("BotControl v10", string.format("%d cmds | bot %d/%d | prefix '%s'", cmdCount, BOT_INDEX, MAX_BOTS, PREFIX))

if ANNOUNCE_LOAD then
    fireChat(string.format("[BotControl v10] loaded | masters: %s | %d cmds | bot %d/%d | %shelp",
        table.concat(MASTER_NAMES, ", "), cmdCount, BOT_INDEX, MAX_BOTS, PREFIX), true)
end
