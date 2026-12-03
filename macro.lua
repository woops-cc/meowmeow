-- ui library loading. loader first, and if github breaks it again (wrong urls, classic) it
-- grabs the lib file directly and sets it up by hand. the loader and i have trust issues
local LOADER_URL    = "https://raw.githubusercontent.com/Null-Cherry/Fire-Library/refs/heads/main/Loader.lua"
local LIBRARY_USERS = {"Null-Cherry", "Its-Kawi"}

local function viaLoader()
    return loadstring(game:HttpGet(LOADER_URL, true))()
end

local function viaFile(user)
    local genv = (getgenv and getgenv()) or _G
    if genv.FireLibrary then return genv.FireLibrary end
    local contents = game:HttpGet("https://raw.githubusercontent.com/"..user.."/Fire-Library/refs/heads/main/Files/Library.lua")
    local first = contents:find("local", 1, true)
    local stop  = first and contents:find(";", first, true)
    if not stop then error("nothing usable came back") end
    local src = "local parent = nil"..contents:sub(stop + 1).."\nreturn require(obj:FindFirstChildOfClass(\"ModuleScript\"))"
    local fn, err = loadstring(src)
    if not fn then error("the library file didn't compile: "..tostring(err)) end
    return fn("FireLibrary")
end

local function loadLibrary()
    local ok, res = pcall(viaLoader)
    if ok and res then return res end
    warn("[geometry dash] the library loader failed ("..tostring(res).."), loading the library file directly")
    for _, user in ipairs(LIBRARY_USERS) do
        local ok2, res2 = pcall(viaFile, user)
        if ok2 and res2 then return res2 end
        warn(("[geometry dash] loading the library from %s failed: %s"):format(user, tostring(res2)))
    end
    warn("[geometry dash] couldn't load the ui library")
    return nil
end

local lib = loadLibrary()
if not lib then return end

-- everything goes through guard() so one ui element dying only takes itself out and not the
-- whole ui. it prints the error too, so i know exactly who to blame
local nothing = setmetatable({}, {__index = function() return function() return nil end end})
local containers = {AddTab=true, AddLeftGroupbox=true, AddRightGroupbox=true, AddGroupbox=true}
local function guard(obj, label)
    if obj == nil or obj == nothing then return nothing end
    return setmetatable({}, {__index = function(_, key)
        local v = obj[key]
        if type(v) ~= "function" then return v end
        return function(_, ...)
            local ok, res = pcall(v, obj, ...)
            if not ok then
                warn(("[geometry dash] ui: %s:%s failed: %s"):format(label, tostring(key), tostring(res)))
                res = nil
            end
            if containers[key] then return guard(res, label.."/"..tostring(key)) end
            return res
        end
    end})
end

local VERSION = "v2.3"  -- bump this every update or the footer lies to everyone

-- colors: galaxy collapse theme, crimson + ink black + white. very emo, i love it
local C_RED   = Color3.fromRGB(196, 30,  58)
local C_STEEL = Color3.fromRGB(208, 208, 214)
local C_BG    = Color3.fromRGB(10,  10,  12)
local C_WHITE = Color3.fromRGB(232, 232, 236)

local WINDOW_OPTIONS = {
    Title    = "<font color='#E8E8EC'><b>geometry dash</b></font><font color='#C41E3A'> botplay</font>",
    Icon     = "125411711221424",
    Footer   = "<font color='#C41E3A'>woops &lt;3</font>  ·  geometry dash  ·  "..VERSION,
    Keybind  = Enum.KeyCode.RightShift,
    NeonType      = "Top",
    NeonThickness = 3,
    AnimationSpeed     = 1.2,
    ShadowTransparency = 0.4,
    ShadowSize         = 20,
    Image             = "112319963433704",
    ImageEnabled      = true,
    ImageTransparency = 0.55,
    ImageColor        = Color3.new(1, 1, 1),
    Theme = { Back=C_BG, Main=C_RED, Stroke=C_STEEL, Text=C_WHITE },
}

-- window creation: fancy version first, if the lib chokes retry without the image + blur,
-- then the bare minimum (potato mode, we dont talk about it)
local window
for attempt = 1, 3 do
    local opts = WINDOW_OPTIONS
    if attempt == 2 then
        opts = {}
        for k, v in pairs(WINDOW_OPTIONS) do opts[k] = v end
        opts.Image, opts.ImageEnabled, opts.Icon, opts.EnableUIBlur = nil, false, nil, false
    elseif attempt == 3 then
        opts = {Title = "geometry dash botplay", Keybind = Enum.KeyCode.RightShift}
    end
    local ok, res = pcall(function() return lib:Window("gdbot_ap", opts) end)
    if ok and res then window = res; break end
    warn(("[geometry dash] window attempt %d failed: %s"):format(attempt, tostring(res)))
end
if not window then return end
local rawWindow = window
window = guard(window, "window")

-- image fix: copies Image into ImageContent after the window builds. no clue why the lib needs me to babysit it like this
task.defer(function()
    task.wait(3)
    local function mirror(inst)
        if not inst then return end
        local busy = false
        local function sync()
            if busy then return end
            local img = inst.Image
            if not img or img == "" then return end
            busy = true
            pcall(function() inst.ImageContent = Content.fromUri(img) end)
            busy = false
        end
        sync()
        inst:GetPropertyChangedSignal("Image"):Connect(sync)
    end
    pcall(function() mirror(window.Window.RealWindow) end)
    pcall(function() mirror(window.Window.RealWindow.Contents.TopbarZone.TitleZone.Icon) end)
    pcall(function()
        local btn = window.MobileButton.CanvasGroup.ImageLabel
        mirror(btn); btn.Visible = true
    end)
end)

-- ---- core ----
local RunService  = game:GetService("RunService")
local RepS        = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")
local StarterGui  = game:GetService("StarterGui")

local TOKEN     = "gdbot"       -- our own input source, the game treats it like one more finger
local TICKLEN   = 1 / 240       -- the physics runs at 240 ticks a second
local TRS       = 4             -- the macro keeps the player's x/y every 4 ticks to check playback against
local MACRO_DIR = "gdmacros"

local cfg = {
    practiceOnly = true,        -- playback only runs in practice mode, so bot runs never count as real completions
    autoPractice = true,
    lockTaps     = true,
    nudge        = 0,
    maxCps       = 0,
    bounds       = true,
    budget       = 1800,
    verify       = true,
    restartOnDeath = true,
    strict       = true,
    partial      = true,
    slice        = 10,
}

-- R = runtime (record/play hooks), P = pathfinder, M = game modules, L = current level
local R = {rec = false, play = false, hooked = false, wantRec = false, wantPlay = false,
    private = setmetatable({}, {__mode = "k"}), ctxs = setmetatable({}, {__mode = "k"})}
local P = {running = false, stop = false}
local M = {}
local L = {}
local logBuf = {}

local function logLine(s)
    logBuf[#logBuf + 1] = string.format("[%.1f] %s", os.clock() % 100000, tostring(s))
    if #logBuf > 400 then table.remove(logBuf, 1) end
end

-- ui calls only ever run on this heartbeat thread. threads that touched game code (hooks, the search, require) can end up
-- without the capability to build gui, which is what the "lacking capability Plugin" warnings were
local jobs = {}
local function onMain(fn) jobs[#jobs + 1] = fn end
RunService.Heartbeat:Connect(function()
    local n = 0
    while jobs[1] and n < 8 do
        local fn = table.remove(jobs, 1)
        local ok, err = pcall(fn)
        if not ok then warn("[geometry dash] ui job failed: " .. tostring(err)) end
        n = n + 1
    end
end)

local lastNote = {}
local function notify(title, text, dur)
    title, text = tostring(title), tostring(text)
    local key = title .. "|" .. text
    local now = os.clock()
    if lastNote[key] and now - lastNote[key] < 3 then return end
    lastNote[key] = now
    local count = 0
    for _ in pairs(lastNote) do count = count + 1 end
    if count > 120 then lastNote = {} end
    logLine(title .. ": " .. text)
    onMain(function()
        local ok = pcall(function() rawWindow:Notification({Title = title, Text = text, Duration = dur or 4}) end)
        if not ok then
            pcall(function() StarterGui:SetCore("SendNotification", {Title = title, Text = (text:gsub("<[^>]+>", "")), Duration = dur or 4}) end)
        end
    end)
end

-- ---- files ----
local function ensureDir()
    if makefolder and isfolder then
        local ok, has = pcall(isfolder, MACRO_DIR)
        if ok and not has then pcall(makefolder, MACRO_DIR) end
    end
end

local function macroPath(key, partial)
    return MACRO_DIR .. "/" .. key .. (partial and "_partial" or "") .. ".json"
end

local function readJson(path)
    local ok, txt = pcall(readfile, path)
    if not ok or type(txt) ~= "string" or txt == "" then return nil end
    local ok2, res = pcall(function() return HttpService:JSONDecode(txt) end)
    if ok2 and type(res) == "table" then return res end
    return nil
end

local function deleteFile(path)
    if isfile then
        local ok, has = pcall(isfile, path)
        if ok and not has then return true end
    end
    if delfile then
        local ok = pcall(delfile, path)
        if ok then return true end
    end
    return (pcall(writefile, path, ""))
end

local function saveMacro(m, partial, cb)
    onMain(function()
        local ok, err = pcall(function()
            ensureDir()
            writefile(macroPath(m.key, partial), HttpService:JSONEncode(m))
        end)
        -- a finished macro makes the old partial one for the same level pointless
        if ok and not partial then deleteFile(macroPath(m.key, true)) end
        if cb then cb(ok, err) end
    end)
end

local function loadMacro(key)
    local m = readJson(macroPath(key, false))
    if m and type(m.ev) == "table" then return m, false end
    m = readJson(macroPath(key, true))
    if m and type(m.ev) == "table" then return m, true end
    return nil
end

-- ---- which level is this? ----
-- snapshot().id is 0 for online / editor levels, which is why every level used to land in level_0.json. so the key is the
-- level's name plus a fingerprint of its objects, and every level gets its own file
local function sanitize(s)
    s = tostring(s or ""):lower():gsub("[^%w]+", "_"):gsub("^_+", ""):gsub("_+$", "")
    if s == "" then s = "level" end
    return s:sub(1, 40)
end

local function looksLikeStore(t)
    return type(t) == "table" and type(rawget(t, "n")) == "number" and type(rawget(t, "x")) == "table"
        and type(rawget(t, "y")) == "table" and type(rawget(t, "id")) == "table"
end

local function findStore(lvl)
    local seen = {}
    local function scan(t, depth)
        if seen[t] then return nil end
        seen[t] = true
        if looksLikeStore(t) then return t end
        if depth >= 3 then return nil end
        local n = 0
        for k, v in pairs(t) do
            n = n + 1
            if n > 80 then break end
            if type(v) == "table" and k ~= "raw" and k ~= "groups" and k ~= "colors" then
                local r = scan(v, depth + 1)
                if r then return r end
            end
        end
        return nil
    end
    return scan(lvl, 0)
end

local function fingerprint(lvl)
    local h = 5381
    local function mix(v)
        v = tonumber(v) or 0
        v = math.floor(v * 8 + 0.5) % 1000003
        h = (h * 131 + v) % 4294967291
    end
    local store = findStore(lvl)
    if store then
        local n = store.n
        mix(n)
        local step = math.max(1, n // 400)
        for i = 1, n, step do mix(store.id[i]); mix(store.x[i]); mix(store.y[i]) end
    else
        local objs = type(lvl.objects) == "table" and lvl.objects or {}
        local n = #objs
        mix(n)
        local step = math.max(1, n // 400)
        for i = 1, n, step do
            local o = objs[i]
            if type(o) == "table" then mix(o.id); mix(o.x); mix(o.y) end
        end
    end
    mix(lvl.maxObjectX); mix(lvl.length)
    for c in tostring(lvl.name or ""):gmatch(".") do mix(c:byte()) end
    return string.format("%08x", math.floor(h))
end

local function levelInfo(lvl)
    local name = tostring(lvl.name or "")
    local id = lvl.levelId or lvl.id
    local fp = fingerprint(lvl)
    local shown = name ~= "" and name or ("level " .. tostring(id or "?"))
    return {name = shown, id = id, fp = fp, key = sanitize(name ~= "" and name or ("level_" .. tostring(id or "x"))) .. "_" .. fp}
end

-- ---- macro data ----
-- a macro is a list of toggle ticks: the finger goes down at ev[1], up at ev[2], down at ev[3]... (ticks since the level
-- started, half ticks are allowed). tx/ty = player x/y every TRS ticks, used to notice a run that left the recorded line
local function summary(m)
    if not m then return "no macro saved for this level" end
    return string.format("%d taps over %.1fs (%s%s)", math.floor(#(m.ev or {}) / 2 + 0.5), (m.ticks or 0) / 240, tostring(m.src or "?"), m.partial and ", partial" or "")
end

local function heldAt(ev, k)
    local lo, hi = 0, #ev
    while lo < hi do
        local mid = (lo + hi + 1) // 2
        if ev[mid] <= k + 0.0001 then lo = mid else hi = mid - 1 end
    end
    return lo % 2 == 1
end

local function firstAtLeast(ev, k)
    local lo, hi = 1, #ev + 1
    while lo < hi do
        local mid = (lo + hi) // 2
        if ev[mid] < k - 0.0001 then lo = mid + 1 else hi = mid end
    end
    return lo
end

local function round3(v) return math.floor(v * 1000 + 0.5) / 1000 end

local function loadModules()
    if M.ok then return true end
    local gd = RepS:FindFirstChild("GDPort")
    if not gd then return false end
    local function req(n)
        local m = gd:FindFirstChild(n)
        if not m then return nil end
        local ok, r = pcall(require, m)
        if ok and type(r) == "table" then return r end
        return nil
    end
    local CR, RS = req("ClientRuntime"), req("RuntimeSupport")
    if CR and RS then M.CR, M.RS, M.ok = CR, RS, true end
    return M.ok == true
end

local function loadPF()
    if M.pf then return true end
    if not loadModules() then return false end
    local gd = RepS:FindFirstChild("GDPort")
    local function req(n)
        local m = gd and gd:FindFirstChild(n)
        if not m then return nil end
        local ok, r = pcall(require, m)
        if ok and type(r) == "table" then return r end
        return nil
    end
    M.GL, M.Sim, M.Eff = req("GameLayer"), req("Simulation"), req("Effects")
    M.pf = (M.GL and M.Sim and M.Eff) and true or false
    return M.pf
end

-- ---- macro runtime ----
-- how the game eats input (RuntimeSupport.advanceTimeWarpFrame): every frame runs a few 1/240 s ticks, and on the LAST tick of the
-- frame it consumes every queued input no matter what timestamp it has. so queueing taps ahead of time (what v1 did, 0.3 s of
-- look-ahead) makes them land up to 0.3 s early. instead the hook below sits in front of advanceTimeWarpFrame and, tick by tick,
-- queues exactly the state the macro wants for THAT tick. recording reads what the physics was actually fed, per tick, so it
-- doesn't depend on timestamps or frame lengths either
local function newCtx()
    return {state = nil, rec = false, play = false, macro = nil, nudge = 0, gate = nil, onDesync = nil,
        ev = {}, tx = {}, ty = {}, trN = 0, curHeld = false, started = false, endTick = 0,
        lastK = nil, injected = -1, bad = 0, warned = false, maxDrift = 0, rollbacks = 0, desyncs = 0, track = false, trk = nil}
end
R.live = newCtx()
R.live.track = true      -- always remember the current attempt (inputs + positions) so a search can be checked against the live game
R.live.gate = function() return (not cfg.practiceOnly) or R.isPractice == true end
R.live.onDesync = function(k, d)
    R.live.desyncs = R.live.desyncs + 1
    -- one notification per 12 seconds at most, the counter is in the status button
    if os.clock() - (R.live.lastDesyncNote or -100) < 12 then return end
    R.live.lastDesyncNote = os.clock()
    notify("macro desync", string.format("off the recorded line at %.2fs (%.1f units, %d so far). restart the level from the very start and try again, or tell me if it keeps happening", k / 240, d, R.live.desyncs), 6)
end

-- the sim's tick counter (1/240 s units). falls back to time * 240 if a build ever drops the field
local function tickOf(st)
    local k = st.tick
    if type(k) == "number" then return k end
    if type(st.time) == "number" then return st.time * 240 end
    return nil
end

local function hookError(err)
    if R.err then return end
    R.err = tostring(err)
    notify("macro", "internal error: " .. R.err:sub(1, 160), 8)
end

local function purgeOurs(tl)
    local q = tl.queue
    for i = #q, 1, -1 do
        if q[i].token == TOKEN then table.remove(q, i) end
    end
    pcall(M.RS.releaseInput, tl.capture, TOKEN)
    pcall(M.RS.releaseInput, tl.input, TOKEN)
end

-- the live attempt as the physics saw it, from tick 0: toggles + player x/y every TRS ticks. used to check that the private simulation
-- agrees with the real game before anything is searched or drawn
local function resetTrk(ctx)
    ctx.trk = {ev = {}, tx = {}, ty = {}, trN = 0, curHeld = false, endTick = 0, valid = true, attempt = ((ctx.trk and ctx.trk.attempt) or 0) + 1}
end

local function trackRecord(ctx, st, k, held)
    local t = ctx.trk
    if not t or not t.valid or st.dead or st.complete or k > 2400 then return end
    local hd = held == true
    if hd ~= t.curHeld then
        t.ev[#t.ev + 1] = math.floor(k * 2 + 0.5) / 2
        t.curHeld = hd
    end
    local kr = math.floor(k + 0.5)
    if math.abs(k - kr) < 0.02 and kr % TRS == 0 then
        local idx = kr // TRS + 1
        t.tx[idx], t.ty[idx] = round3(st.x), round3(st.y)
        if idx > t.trN then t.trN = idx end
    end
    t.endTick = k
end

local function resetRec(ctx)
    ctx.ev, ctx.tx, ctx.ty, ctx.trN, ctx.curHeld, ctx.endTick = {}, {}, {}, 0, false, 0
end

local function rollbackRec(ctx, k)
    local ev = ctx.ev
    while #ev > 0 and ev[#ev] >= k - 0.01 do ev[#ev] = nil end
    ctx.curHeld = (#ev % 2 == 1)
    local keep = 0
    while keep * TRS < k - 0.01 do keep = keep + 1 end
    for i = #ctx.tx, keep + 1, -1 do ctx.tx[i], ctx.ty[i] = nil, nil end
    if ctx.trN > keep then ctx.trN = keep end
end

local function rolledBack(ctx, tl, k)
    ctx.rollbacks = ctx.rollbacks + 1
    if ctx.track then
        if k <= 1.0 then resetTrk(ctx) elseif ctx.trk then ctx.trk.valid = false end    -- a checkpoint respawn doesn't start from tick 0
    end
    ctx.injected = -1
    ctx.bad, ctx.warned = 0, false
    if ctx.play then purgeOurs(tl) end
    if ctx.rec then
        if k <= 1.0 then resetRec(ctx); ctx.started = true
        elseif ctx.started then rollbackRec(ctx, k) end
    end
end

-- records what the physics saw for the tick about to run: finger state changes and the player's position
local function record(ctx, st, k, held)
    if not ctx.started or st.dead or st.complete then return end
    local hd = held == true
    if hd ~= ctx.curHeld then
        ctx.ev[#ctx.ev + 1] = math.floor(k * 2 + 0.5) / 2
        ctx.curHeld = hd
    end
    local kr = math.floor(k + 0.5)
    if math.abs(k - kr) < 0.02 and kr % TRS == 0 then
        local idx = kr // TRS + 1
        ctx.tx[idx], ctx.ty[idx] = round3(st.x), round3(st.y)
        if idx > ctx.trN then ctx.trN = idx end
    end
    ctx.endTick = k
end

-- the sim is deterministic, so at the same tick the player must be on the recorded spot
local function check(ctx, st, k)
    local m = ctx.macro
    if not m.tx or (ctx.nudge or 0) ~= 0 or st.dead then return end
    local kr = math.floor(k + 0.5)
    if math.abs(k - kr) > 0.02 or kr % TRS ~= 0 then return end
    local idx = kr // TRS + 1
    local ex, ey = m.tx[idx], m.ty[idx]
    if not ex or not ey then return end
    local d = math.max(math.abs(st.x - ex), math.abs(st.y - ey))
    if d > ctx.maxDrift then ctx.maxDrift = d end
    if d > 1.0 and not ctx.firstBad then ctx.firstBad = {k = kr, d = d, x = st.x, y = st.y, ex = ex, ey = ey} end
    if d > 0.75 then
        ctx.bad = ctx.bad + 1
        if ctx.bad >= 4 and not ctx.warned then
            ctx.warned = true
            if ctx.onDesync then ctx.onDesync(kr, d) end
        end
    else
        ctx.bad = 0
    end
end

-- puts the macro's finger state for the tick [k0, k0 + 1) into the game's queue. base = timeline clock at the start of that tick.
-- an event in the first half of the tick lands at +0.25 tick, one in the second half at +0.75 (that is what makes the game split the
-- tick, same as the original run did). sequence = 0 so it counts as queued before the frame even when we add it mid frame
local function inject(ctx, tl, k0, base)
    local m = ctx.macro
    if not m or not ctx.play then return end
    local kr = math.floor(k0 + 0.5)
    if math.abs(k0 - kr) > 0.02 or kr <= ctx.injected then return end
    if ctx.gate and not ctx.gate() then return end
    ctx.injected = kr
    local ev = m.ev
    local k = kr - (ctx.nudge or 0)
    local cap = tl.capture.sources[TOKEN]
    local capHeld = cap ~= nil and cap.jump == true
    local d = heldAt(ev, k - 0.25)
    local function put(te, down)
        local e = M.origQI(tl, te, TOKEN, "jump", down)
        if e then e.sequence = 0 end
    end
    if capHeld ~= d then put(base + TICKLEN * 0.02, d) end
    local i = firstAtLeast(ev, k)
    while ev[i] and ev[i] < k + 0.999 do
        d = not d
        local frac = ev[i] - k
        put(base + TICKLEN * (frac < 0.5 and 0.25 or 0.75), d)
        i = i + 1
    end
end

local function preFrame(ctx, tl, st)
    local k = tickOf(st)
    if not k then return end
    if ctx.rec and not ctx.started and k <= 1.0 then resetRec(ctx); ctx.started = true end
    if ctx.track and k <= 1.0 and (not ctx.trk or not ctx.trk.valid) then resetTrk(ctx) end
    if ctx.lastK and k < ctx.lastK - 0.25 then rolledBack(ctx, tl, k) end
    ctx.lastK = k
    if ctx.play and ctx.macro then inject(ctx, tl, k, tl.clock) end
end

-- runs right before the physics of every segment (a tick, or half a tick when the game splits it for a click between steps)
local function segment(ctx, tl, st, held, simh)
    local k = tickOf(st)
    if not k then return end
    if ctx.lastK and k < ctx.lastK - 0.25 then rolledBack(ctx, tl, k) end
    ctx.lastK = k
    if ctx.track then trackRecord(ctx, st, k, held) end
    if ctx.rec then record(ctx, st, k, held) end
    if ctx.play and ctx.macro then
        check(ctx, st, k)
        if not M.RS.stepLastOfFrame then inject(ctx, tl, k + simh * 240, tl.clock + simh) end
    end
end

local function pickCtx(tl)
    local c = R.ctxs[tl]
    if c then return c end
    if R.private[tl] then return nil end
    local live = R.live
    if (live.rec or live.play or live.track) and M.CR then
        local lyr = M.CR.layer
        if type(lyr) == "table" and lyr.timeline == tl and type(lyr.state) == "table" then
            live.state = lyr.state
            return live
        end
    end
    return nil
end

local function installHooks()
    if R.hooked then return end
    local RS = M.RS
    R.hooked = true
    M.origAdv, M.origQI, M.origQR = RS.advanceTimeWarpFrame, RS.queueInput, RS.queueRelease
    RS.advanceTimeWarpFrame = function(tl, dt, now, options, onStep, isRelevant)
        local ctx = pickCtx(tl)
        if not ctx or type(onStep) ~= "function" or type(ctx.state) ~= "table" then
            return M.origAdv(tl, dt, now, options, onStep, isRelevant)
        end
        local st = ctx.state
        local ok, err = pcall(preFrame, ctx, tl, st)
        if not ok then hookError(err) end
        local function step(h, held, pressed, left, right, edges, simh, scale)
            local ok2, err2 = pcall(segment, ctx, tl, st, held, simh or h)
            if not ok2 then hookError(err2) end
            return onStep(h, held, pressed, left, right, edges, simh, scale)
        end
        return M.origAdv(tl, dt, now, options, step, isRelevant)
    end
    -- while a macro plays your own presses are dropped (releases always pass, so nothing can get stuck down)
    RS.queueInput = function(tl, time, token, action, down)
        if down == true and token ~= TOKEN and cfg.lockTaps and R.live.play and not R.private[tl] and not R.ctxs[tl] then
            -- only lock while the macro is really driving the level, so you can take over when it ends or isn't there
            local live = R.live
            local m, st = live.macro, live.state
            if m and st and live.gate() and (tickOf(st) or 0) <= (m.ticks or 0) + 8 then return nil end
        end
        return M.origQI(tl, time, token, action, down)
    end
    RS.queueRelease = function(tl, time, token)
        return M.origQR(tl, time, token)
    end
end

local function removeHooks()
    if not R.hooked or R.verifying then return end
    R.hooked = false
    local RS = M.RS
    if RS.advanceTimeWarpFrame ~= M.origAdv then RS.advanceTimeWarpFrame = M.origAdv end
    if RS.queueInput ~= M.origQI then RS.queueInput = M.origQI end
    if RS.queueRelease ~= M.origQR then RS.queueRelease = M.origQR end
end

local function liveTimeline()
    local lyr = M.CR and M.CR.layer
    return type(lyr) == "table" and lyr.timeline or nil
end

local function buildRecorded(partial)
    local c = R.live
    local m = {v = 3, key = L.info.key, name = L.info.name, src = "recorded", partial = partial or nil, ticks = math.floor(c.endTick), ev = {},
        trStep = TRS, tx = {}, ty = {}}
    for i, v in ipairs(c.ev) do m.ev[i] = v end
    if #m.ev % 2 == 1 then m.ev[#m.ev + 1] = m.ticks + 1 end
    for i = 1, c.trN do
        m.tx[i] = c.tx[i] or m.tx[i - 1] or 0
        m.ty[i] = c.ty[i] or m.ty[i - 1] or 0
    end
    return m
end

local function finishRecording()
    local c = R.live
    local m = buildRecorded(false)
    c.rec, c.started = false, false
    R.wantRec = false
    c.macro = m
    saveMacro(m, false, function(ok)
        notify("macro recorded", summary(m) .. (ok and " (saved)" or " (couldn't save the file)"), 6)
    end)
    onMain(function() if R.uiRec then R.uiRec:SetValue(false) end end)
end

-- ---- the loop (heartbeat, never inside the game's own threads) ----
local function onLevel(lyr)
    R.lvl = lyr.level
    local ok, info = pcall(levelInfo, lyr.level)
    L.info = ok and info or {key = "level_unknown", name = "unknown level", fp = "00000000"}
    local live = R.live
    local m, partial = loadMacro(L.info.key)
    if m and partial then m.partial = true end
    live.macro = m
    live.injected, live.lastK, live.bad, live.warned, live.maxDrift = -1, nil, 0, false, 0
    resetRec(live)
    live.started = false
    live.trk = nil
    R.practiceWarned = false
    notify("level", L.info.name .. ": " .. summary(m), 4)
end

local function applyModes()
    local live = R.live
    local tl = liveTimeline()
    if R.wantRec and not live.rec then
        live.rec, live.play = true, false
        R.play = false
        resetRec(live)
        live.started = (live.state and tickOf(live.state) or 99) <= 1.0
        installHooks()
        notify("macro", live.started and "<font color='#C41E3A'>recording</font>, play the level" or "recording starts when the level restarts from the beginning (die or restart)", 4)
    elseif not R.wantRec and live.rec then
        live.rec, live.started = false, false
        notify("macro", "stopped recording", 3)
    end
    if R.wantPlay and not live.play then
        live.rec, live.play = false, true
        live.injected, live.bad, live.warned, live.maxDrift = -1, 0, false, 0
        installHooks()
        if live.macro then notify("macro", "<font color='#C41E3A'>playing</font> | " .. summary(live.macro), 4)
        else notify("macro", "no macro saved for this level yet, record one or use the pathfinder", 5) end
    elseif not R.wantPlay and live.play then
        live.play = false
        if tl then purgeOurs(tl) end
        notify("macro", "stopped playing", 3)
    end
    if live.rec ~= R.rec then R.rec = live.rec end
    if live.play ~= R.play then R.play = live.play end
end

local function poll(dt)
    if not loadModules() then return end
    local CR = M.CR
    local lyr = CR.layer
    if type(lyr) ~= "table" or type(lyr.level) ~= "table" or type(lyr.state) ~= "table" then return end
    local live = R.live
    live.state = lyr.state
    if lyr.level ~= R.lvl then onLevel(lyr) end
    if not R.hooked then installHooks() end
    applyModes()
    R.snapT = (R.snapT or 0) - dt
    if R.snapT <= 0 then
        R.snapT = 0.25
        local ok, snap = pcall(CR.snapshot)
        if ok and type(snap) == "table" then
            R.isPractice = snap.practice == true
            R.snap = {practice = snap.practice == true, dead = snap.dead == true, complete = snap.complete == true, paused = snap.paused == true}
        end
    end
    local snap = R.snap
    if (live.rec or live.play) and cfg.autoPractice and snap and not snap.practice and not snap.dead and not snap.complete
        and (not R.lastPrac or os.clock() - R.lastPrac > 1) then
        R.lastPrac = os.clock()
        pcall(CR.enterPractice)
        R.snapT = 0
    end
    if live.play and cfg.practiceOnly and not cfg.autoPractice and snap and not snap.practice and not R.practiceWarned then
        R.practiceWarned = true
        notify("macro", "playback only runs in practice mode, so bot runs dont count. turn practice mode on (or switch that off in the macro tab)", 6)
    end
    if live.rec and live.started and (lyr.state.complete == true or (snap and snap.complete)) then finishRecording() end
    if live.play and cfg.restartOnDeath and live.macro and snap and snap.dead and not snap.complete then
        -- after a death the game respawns at a practice checkpoint, whose state is not the one the tick exact macro was made for.
        -- restart from the very start instead (this also clears the checkpoints)
        R.deadSince = R.deadSince or os.clock()
        if os.clock() - R.deadSince > 0.45 and (not R.lastRestart or os.clock() - R.lastRestart > 2) then
            R.lastRestart = os.clock()
            if pcall(CR.pauseRestart, true) then notify("macro", "died, restarting from the very start so the macro lines up again", 3) end
        end
    else
        R.deadSince = nil
    end
end

RunService.Heartbeat:Connect(function(dt)
    if P.wantRun then
        P.wantRun = false
        if R.startPathfinder then R.startPathfinder() end
    end
    if P.wantDump then
        P.wantDump = false
        if R.startDump then R.startDump() end
    end
    local ok, err = pcall(poll, dt)
    if not ok and os.clock() - (R.lastErr or 0) > 3 then
        R.lastErr = os.clock()
        warn("[geometry dash] loop error: " .. tostring(err))
        logLine("loop error: " .. tostring(err))
    end
end)

-- ---- pathfinder ----
-- runs the game's own physics (GameLayer + Simulation) in a private copy of the level and searches for the taps that get through.
-- v1 was a depth first search that walked into a dead end and then had to backtrack through every choice it made since, which blows
-- up on waves (a bait portal kills you a second after you touch it). this one is a breadth first sweep: it keeps EVERY state that is
-- still alive at each step (merged when two states are basically the same), so a doomed state just dies out on its own
local function deep(v, seen)
    if type(v) ~= "table" then return v end
    if seen[v] then return seen[v] end
    local c = {}
    seen[v] = c
    for k, x in pairs(v) do c[k] = deep(x, seen) end
    local mt = getmetatable(v)
    if mt then setmetatable(c, mt) end
    return c
end

-- iso = true builds the private level WITHOUT the runtime caches the game hangs on the level table (names starting with "_", for example
-- the level timeline and world). with a shallow copy those objects were shared with the live game, so the live level running behind the
-- menu could change what the search saw. if the game can't build a sim without them, the caller falls back to a plain shallow copy
local function buildSim(forcePointer, iso)
    local live = M.CR.layer
    if type(live) ~= "table" or type(live.level) ~= "table" then return nil, "open a level first (you have to be inside it)" end
    local lvl = live.level
    if lvl.platformer or lvl.isPlatformer then return nil, "platformer levels aren't supported yet" end
    local lvl2 = {}
    for k, v in pairs(lvl) do
        if not (iso and type(k) == "string" and k:sub(1, 1) == "_") then lvl2[k] = v end
    end
    lvl2._lifecycleLayer = nil
    for _, k in ipairs({"groups", "colors", "colorDefinitions", "colorAlpha", "colorBlending"}) do
        if type(lvl[k]) == "table" then lvl2[k] = deep(lvl[k], {}) end
    end
    setmetatable(lvl2, getmetatable(lvl))
    local ok, state = pcall(M.Sim.new, lvl2)
    if not ok then return nil, "the game couldn't build a private sim: " .. tostring(state):sub(1, 90) end
    local eff = M.Eff.new(lvl2)
    local input = M.RS.newInput()
    local tl = M.RS.newTimeline(input, 0)
    R.private[tl] = true
    local layer = M.GL.new({level = lvl2, state = state, effects = eff, renderer = nil, shake = nil, support = M.RS, timeline = tl, clock = 0,
        quantum = not lvl.platformer,
        hooks = {isPaused = function() return false end, completeTimers = true, quitLevel = function() end}})
    layer:start()
    if forcePointer then lvl2._lifecycleLayer = layer end
    -- the layer eats its first couple of steps as warm up frames, do that now so every run from the checkpoint behaves the same
    for _ = 1, 4 do
        if (layer.skipFrames or 0) > 0 then layer:steps(1 / 60) end
    end
    -- some levels hold the player for a start delay in which no ticks run. clear it the same way the game does when it runs out, so
    -- every decision step really is E ticks and the checkpoint we search from is the first real tick
    local cs = layer.checkpointState
    if type(cs) == "table" and cs.startDelay then
        logLine("cleared a start delay of " .. tostring(cs.startDelay))
        cs.startDelay = nil
        cs.gameStarted = true
    end
    return {state = state, layer = layer, tl = tl, level = lvl2}
end

local function zeroTimeline(S)
    local tl = S.tl
    tl.remainder, tl.debt, tl._debtTicks = 0, 0, 0
    local q = tl.queue
    for i = #q, 1, -1 do table.remove(q, i) end
    if type(tl.frames) == "table" then
        for i = #tl.frames, 1, -1 do table.remove(tl.frames, i) end
    end
end

-- makes the timeline's finger state match a node. restoring a checkpoint only restores the player, not the finger, and the game
-- decides "was this a fresh press?" from the finger state, so a stale one would change the physics
local function setHeld(S, held)
    local tl, RS = S.tl, M.RS
    RS.releaseInput(tl.input, TOKEN)
    RS.releaseInput(tl.capture, TOKEN)
    if held then
        RS.setInput(tl.input, TOKEN, "jump", true)
        RS.setInput(tl.capture, TOKEN, "jump", true)
    end
    tl.input.pressed, tl.input.pressed2 = false, nil
    tl.capture.pressed, tl.capture.pressed2 = false, nil
end

local function finished(S)
    local st = S.state
    return st.complete == true or st._nativeEndLocked == true
end

local function sig(S)
    local s = S.state
    return string.format("%.4f|%.4f|%.3f|%s|%s|%.3f", s.x or 0, s.y or 0, s.tick or 0, tostring(s.dead), tostring(s.mode), s.vy or 0)
end

-- test patterns for the self test. the player has to survive the pattern for the test to mean anything, so the first one that
-- gets far enough is used
local PATS = {
    function(i) return (i // 2) % 2 == 0 end,
    function(i) return (i // 4) % 2 == 0 end,
    function(i) return false end,
    function(i) return true end,
    function(i) return (i // 1) % 2 == 0 end,
    function(i) return (i // 8) % 2 == 0 end,
}

local function runPat(S, pat, from, to)
    for i = from, to do
        S.layer:steps(1 / 60, {{TOKEN, "jump", pat(i)}})
        if S.state.dead then return i end
    end
    return to
end

-- same input twice must give the same result, and so must "restore a checkpoint taken halfway and carry on"
local function selfTest(S)
    local function fresh() M.Sim.reset(S.state, S.cp0); zeroTimeline(S); setHeld(S, false) end
    local pat, n = PATS[1], 0
    for _, cand in ipairs(PATS) do
        fresh()
        local got = runPat(S, cand, 1, 90)
        if got > n and not S.state.dead then pat, n = cand, got end
        if got > n and n < 90 then pat, n = cand, got end
        if n >= 90 then break end
    end
    if n < 10 then return true, "short" end
    fresh(); runPat(S, pat, 1, n)
    if (S.state.tick or 0) < n and not S.state.dead then return false, "the simulation doesn't advance" end
    local a = sig(S)
    fresh(); runPat(S, pat, 1, n)
    if a ~= sig(S) then return false, "not deterministic" end
    local mid = n // 2
    fresh(); runPat(S, pat, 1, mid)
    local cp = M.Sim.checkpoint(S.state)
    runPat(S, pat, mid + 1, n)
    local c = sig(S)
    M.Sim.reset(S.state, cp); zeroTimeline(S); setHeld(S, pat(mid))
    runPat(S, pat, mid + 1, n)
    if c ~= sig(S) then return false, "restoring a checkpoint changes the result" end
    return true
end

local function keyOf(st, held)
    return string.format("%s|%d|%d|%d|%s|%s|%s", tostring(st.mode), math.floor((st.x or 0) / 2), math.floor((st.y or 0) + 0.5),
        math.floor((st.vy or 0) / 2 + 0.5), tostring(st.gravity), tostring(st.grounded), held and "1" or "0")
end

local function toToggles(path, E)
    local ev, prev = {}, false
    for d = 1, #path do
        if path[d] ~= prev then ev[#ev + 1] = (d - 1) * E; prev = path[d] end
    end
    if prev then ev[#ev + 1] = #path * E end
    return ev
end

local function endXOf()
    local lyr = M.CR.layer
    local ok, snap = pcall(M.CR.snapshot)
    if ok and type(snap) == "table" and type(snap.classicEnd) == "table" and type(snap.classicEnd.portalX) == "number" then
        return snap.classicEnd.portalX
    end
    return type(lyr) == "table" and type(lyr.level) == "table" and (lyr.level.maxObjectX or lyr.level.length) or nil
end

-- run ahead, find where it dies, try clicks near that spot, keep the one that survives longest.
-- (v2.x searched every hold/release combination around a death point: thousands of tries per obstacle, which is why it never got past
-- the first click on a real level.) here the sim is the judge: from a state, keep the current input ("inertia") until the player dies,
-- then for each possible click time before that moment restore, click, and see how far it gets. the best few become the options, the
-- rest of the level is searched from the best one, and if that dead ends it backs up to the next option. plain taps for cube, ball,
-- ufo, robot, spider and swing, press / release toggles for ship and wave. orbs, pads and portals need no special code: a click at the
-- right tick near an orb is simply the one that survives
local function ema(avg, x) return avg and (avg * 0.85 + x * 0.15) or x end

local HOLD_MODES = {ship = true, wave = true, dart = true}

local function copyList(t, n)
    local c = {}
    for i = 1, (n or #t) do c[i] = t[i] end
    return c
end

-- y range the level lives in, so a route that flies off into the void (reverse gravity with no ceiling) isn't counted as a way through
local function levelBounds(lvl)
    local ys = {}
    local store = findStore(lvl)
    if store then
        local n = store.n
        local step = math.max(1, n // 3000)
        for i = 1, n, step do
            local y = tonumber(store.y[i])
            if y then ys[#ys + 1] = y end
        end
    elseif type(lvl.objects) == "table" then
        local step = math.max(1, #lvl.objects // 3000)
        for i = 1, #lvl.objects, step do
            local o = lvl.objects[i]
            if type(o) == "table" and tonumber(o.y) then ys[#ys + 1] = tonumber(o.y) end
        end
    end
    if #ys < 20 then return nil end
    table.sort(ys)
    return {minY = ys[math.max(1, math.floor(#ys * 0.01))] - 700, maxY = ys[math.min(#ys, math.ceil(#ys * 0.99))] + 700}
end

local ORB_IDS = {[36] = true, [84] = true, [141] = true, [1022] = true, [1330] = true, [1333] = true, [1594] = true, [1704] = true, [1751] = true, [3027] = true}

-- where the orbs are, sorted by x. the search uses them to aim a "setup" click (the jump that reaches an orb) before looking for the click on the orb
local function levelOrbs(lvl)
    local out = {}
    local store = findStore(lvl)
    if store then
        for i = 1, store.n do
            if ORB_IDS[store.id[i]] then out[#out + 1] = {x = tonumber(store.x[i]) or 0, y = tonumber(store.y[i]) or 0} end
        end
    elseif type(lvl.objects) == "table" then
        for _, o in ipairs(lvl.objects) do
            if type(o) == "table" and ORB_IDS[o.id] then out[#out + 1] = {x = tonumber(o.x) or 0, y = tonumber(o.y) or 0} end
        end
    end
    table.sort(out, function(a, b) return a.x < b.x end)
    return out
end

local function lastPressBefore(ev, t)
    local i = firstAtLeast(ev, t) - 1          -- last toggle strictly before t
    if i % 2 == 0 then i = i - 1 end           -- presses are the odd entries
    return i >= 1 and ev[i] or -1000
end

local function planPhase(S, opt)
    local state = S.state
    local strict, startMode, bounds = opt.strict, opt.startMode, opt.bounds
    local orbs = opt.orbs
    local gap = opt.gap or 1
    local ev = copyList(opt.ev)
    local anchors = {{tick = opt.tick, cp = opt.cp, held = (#ev % 2 == 1)}}
    local K, HB, HC = 32, 480, 200
    local stats = {evals = 0, restores = 0, saves = 0, calls = 0}
    local tStep, tRs, tCp
    local rej
    local deadKeys = {}
    local t0 = os.clock()
    local lastNote, lastYield = t0, t0
    local slice = cfg.slice / 1000
    local limit = opt.deadline or (t0 + cfg.budget)
    local maxTick, bestEv = opt.tick, copyList(ev)
    local lastGain = 0
    local diagCount = 0
    local stallEvals = opt.stall or 6000

    local function tk() return math.floor((tickOf(state) or 0) + 0.5) end

    local function reasonNow()
        if state.dead then return "dead" end
        if finished(S) then return "finished" end
        if strict and state.mode ~= startMode then return "reject" end
        if bounds and ((state.y or 0) > bounds.maxY or (state.y or 0) < bounds.minY) then return "oob" end
        return nil
    end

    local function stepN(n, held)
        local c0 = os.clock()
        S.layer:steps(n * TICKLEN, {{TOKEN, "jump", held}})
        tStep = ema(tStep, os.clock() - c0)
        stats.calls = stats.calls + 1
    end

    -- plays the committed inputs from tick k0 up to k1 (never across a toggle, so every call has one steady input)
    local function advance(k0, k1)
        local k = k0
        while k < k1 do
            local n = math.min(4, k1 - k)
            local nx = ev[firstAtLeast(ev, k + 1)]
            if nx and nx - k < n then n = nx - k end
            stepN(n, heldAt(ev, k))
            k = k + n
            if state.dead then return false end
        end
        return true
    end

    local function ensureAt(t)
        local ai = #anchors
        while ai > 1 and anchors[ai].tick > t do ai = ai - 1 end
        local a = anchors[ai]
        local c0 = os.clock()
        M.Sim.reset(state, a.cp); zeroTimeline(S); setHeld(S, a.held)
        tRs = ema(tRs, os.clock() - c0)
        stats.restores = stats.restores + 1
        return advance(a.tick, t)
    end

    local function saveAnchor(held)
        local c0 = os.clock()
        anchors[#anchors + 1] = {tick = tk(), cp = M.Sim.checkpoint(state), held = held}
        tCp = ema(tCp, os.clock() - c0)
        stats.saves = stats.saves + 1
        if #anchors > 64 then
            -- checkpoints can be big: thin out the old ones (backing up that far is rare, it just replays more)
            local n, thin = #anchors, {anchors[1]}
            for i = 2, n - 24 do
                if i % 2 == 0 then thin[#thin + 1] = anchors[i] end
            end
            for i = n - 23, n do thin[#thin + 1] = anchors[i] end
            anchors = thin
        end
    end

    -- keep the input as it is until the player dies, leaves the level, or the horizon is reached
    local function run(h, horizon, wantAnchors, hits)
        local k0 = tk()
        local lastA = k0
        local oi, bestD, bestY = 1, 1e9, -1e9
        if orbs and #orbs > 0 then
            local lo, hi = 1, #orbs
            local xmin = (state.x or 0) - 60
            while lo < hi do
                local mid = (lo + hi) // 2
                if orbs[mid].x < xmin then lo = mid + 1 else hi = mid end
            end
            oi = lo
        end
        while true do
            local kBefore = tk()
            stepN(4, h)
            local r = reasonNow()
            local k = tk()
            if orbs then
                local px, py = state.x or 0, state.y or 0
                while orbs[oi] and orbs[oi].x < px - 60 do oi = oi + 1 end
                local j = oi
                local chunkMin = 1e9
                while orbs[j] and orbs[j].x <= px + 60 do
                    local dx, dy = px - orbs[j].x, py - orbs[j].y
                    local d = math.sqrt(dx * dx + dy * dy)
                    if d < bestD then bestD = d end
                    if d < chunkMin then chunkMin = d end
                    j = j + 1
                end
                if chunkMin < 40 and (state.y or 0) > bestY then bestY = state.y or 0 end
                if hits and chunkMin < 40 then hits[#hits + 1] = {k = kBefore, y = state.y or 0} end      -- the player is inside an orb's reach during this chunk
            end
            if r then
                if r == "reject" and (not rej or k > rej.tick) then
                    rej = {tick = k, ev = copyList(ev), cp = M.Sim.checkpoint(state), held = h}
                end
                return r, k, bestD, bestY
            end
            if k - k0 >= horizon then return "horizon", k, bestD, bestY end
            if wantAnchors and k - lastA >= K then saveAnchor(h); lastA = k end
        end
    end

    local function startFrame(h)
        local T = tk()
        local hits = {}
        local status, D = run(h, HB, true, hits)
        while status == "horizon" do
            if D > maxTick then maxTick, bestEv, lastGain = D, copyList(ev), stats.evals end
            if P.stop or os.clock() > limit then break end
            status, D = run(h, HB, true, hits)
            local now = os.clock()
            if now - lastYield > slice then task.wait(); lastYield = os.clock() end
        end
        if D > maxTick then maxTick, bestEv, lastGain = D, copyList(ev), stats.evals end
        return {T = T, h = h, status = status, D = D, hits = hits, mode = state.mode, x = state.x, y = state.y, vy = state.vy, grav = state.gravity}
    end

    -- one candidate: click (or toggle) at tick t, then keep the input and see how far it gets. leaves the committed path untouched
    local function evalCand(f, t, len)
        stats.evals = stats.evals + 1
        if not ensureAt(t) then return nil end
        local h = heldAt(ev, t)
        local n0 = #ev
        local mode = state.mode
        local tap = not HOLD_MODES[mode]
        if tap and (not len or len < 1) then len = 2 end
        local hAfter
        if tap and h then
            ev[n0 + 1] = t                                  -- finger is still down from a hold mode: release it
            hAfter = false
        elseif tap then
            if t - lastPressBefore(ev, t) < gap then return nil end
            ev[n0 + 1], ev[n0 + 2] = t, t + len
            stepN(len, true)
            hAfter = false
            local r0 = reasonNow()
            if r0 then
                ev[n0 + 1], ev[n0 + 2] = nil, nil
                if r0 == "finished" then return {t = t, len = len, D = tk(), status = "finished", key = "fin"} end
                return nil
            end
        else
            if not h and t - lastPressBefore(ev, t) < gap then return nil end
            ev[n0 + 1] = t
            hAfter = not h
        end
        local key = keyOf(state, hAfter)
        local status, D, orbD, orbY = run(hAfter, HC, false)
        ev[n0 + 1], ev[n0 + 2] = nil, nil
        local slack = (not tap) and math.max(2, math.floor(0.3 * (f.D - f.T))) or 2
        local viable = status == "finished" or status == "horizon" or D >= f.D + ((tap and not h) and 4 or 1)
        if not viable and D < f.D - slack then return nil end
        local score = (status == "finished" and 2e9) or (status == "horizon" and 1e9) or D       -- surviving to the horizon beats any death, whenever the click was
        return {t = t, len = (tap and not h) and len or 0, D = D, score = score, status = status, key = key, setup = not viable, orbD = orbD, orbY = orbY}
    end

    local function tapLens(mode)
        if mode == "robot" then return {3, 8, 14, 22, 32} end     -- a robot jumps higher the longer you hold
        return {2}
    end

    -- every click time in the window is played out by the game's own physics (the "green line" of that click). the latest viable one is found
    -- first; for tap modes the click in the MIDDLE of the safe window is then tried first instead, because an edge click survives by a hair and
    -- lands wherever the next hazard happens to be
    local function scan(f, lens, offset, stride, wide)
        local cands, setups, scanned, since = {}, {}, 0, 0
        local hi = f.D - 1 - (offset or 0)
        local lo = f.T
        -- the run passes an orb: the click that matters happens while overlapping it. highest overlap first, a handful of ticks around each.
        -- for the child of a setup click this is the only thing worth trying (a second click away from an orb does nothing useful)
        local function orbScan()
            local list = copyList(f.hits)
            table.sort(list, function(a, b) return a.y > b.y end)
            local done, evals = {}, 0
            for _, hit in ipairs(list) do
                for t = hit.k - 1, hit.k + 4 do
                    if t >= f.T and t <= f.D - 1 and not done[t] then
                        done[t] = true
                        evals = evals + 1
                        for _, len in ipairs(lens) do
                            local c = evalCand(f, t, len)
                            if c and not c.setup and not deadKeys[(t + c.len) .. "|" .. c.key] then cands[#cands + 1] = c end
                        end
                    end
                end
                if #cands >= 3 or evals >= 40 then break end
            end
        end
        if (f.setupDepth or 0) > 0 and f.hits and #f.hits > 0 then
            orbScan()
            if #cands > 0 then
                table.sort(cands, function(a, b)
                    if a.score ~= b.score then return a.score > b.score end
                    return a.t > b.t
                end)
                return cands
            end
        end
        local skipStride = (f.setupDepth or 0) > 0 and f.hits and #f.hits > 0 and not wide
        for t = hi, lo, -stride do
            if skipStride or P.stop or os.clock() > limit then break end
            for _, len in ipairs(lens) do
                local c = evalCand(f, t, len)
                scanned = scanned + 1
                if c and not deadKeys[(t + c.len) .. "|" .. c.key] then
                    if c.setup then
                        if #setups < 60 then setups[#setups + 1] = c end
                    else
                        cands[#cands + 1] = c
                        since = 0
                    end
                end
            end
            if #cands > 0 then since = since + 1 end
            if wide then
                if #cands >= 48 or scanned >= 900 then break end
            elseif #cands >= 8 or (#cands > 0 and since >= 6) or scanned >= 400 then break end
            local now = os.clock()
            if now - lastYield > slice then task.wait(); lastYield = os.clock() end
        end
        -- best option first: survives longest (a survivor to the horizon beats any death), ties go to the later click
        table.sort(cands, function(a, b)
            if a.score ~= b.score then return a.score > b.score end
            return a.t > b.t
        end)
        local hold = HOLD_MODES[state.mode]
        if #cands > 0 and not hold and cands[1].len > 0 then
            local top = cands[1]
            local lowT, tt, misses = top.t, top.t - 1, 0
            while tt >= f.T and misses < 3 and top.t - tt < 90 do
                local c2 = evalCand(f, tt, top.len)
                if c2 and not c2.setup and c2.score >= top.score - 6 then lowT = tt; misses = 0 else misses = misses + 1 end
                tt = tt - 1
                local now = os.clock()
                if now - lastYield > slice then task.wait(); lastYield = os.clock() end
            end
            local midT = (top.t + lowT) // 2
            if midT ~= top.t then
                local cm = evalCand(f, midT, top.len)
                if cm and not cm.setup and not deadKeys[(midT + cm.len) .. "|" .. cm.key] then table.insert(cands, 1, cm) end
            end
        end
        if #cands == 0 and (f.setupDepth or 0) == 0 and f.hits and #f.hits > 0 then orbScan() end
        if #cands == 0 and (f.setupDepth or 0) < (hold and 3 or 2) and #setups > 0 then
            -- nothing gets further with one click: try a click that only sets up the next one (a jump that reaches an orb, the first of a
            -- double jump, the first turn of a zigzag). clicks whose path passes closest to an orb go first, never two right next to each other
            local function take(s)
                if #cands >= 20 or (s.orbD or 1e9) >= 45 then return end
                for _, c in ipairs(cands) do if math.abs(c.t - s.t) < 3 then return end end
                cands[#cands + 1] = s
            end
            table.sort(setups, function(a, b) return (a.orbY or -1e9) > (b.orbY or -1e9) end)
            for i, s in ipairs(setups) do if i <= 14 then take(s) end end
            table.sort(setups, function(a, b) return (a.orbD or 1e9) < (b.orbD or 1e9) end)
            for _, s in ipairs(setups) do take(s) end
            if #cands == 0 then
                table.sort(setups, function(a, b) return a.t > b.t end)
                local step = math.max(1, #setups // 6)
                for i = 1, #setups, step do
                    if #cands < 6 then cands[#cands + 1] = setups[i] end
                end
            end
        end
        return cands
    end

    local function commit(f, c)
        local n = #ev
        while n > 0 and ev[n] >= c.t do ev[n] = nil; n = n - 1 end
        while #anchors > 1 and anchors[#anchors].tick > c.t do anchors[#anchors] = nil end
        if not ensureAt(c.t) then error("replay diverged: a restored checkpoint did not play out the same way") end
        local h = heldAt(ev, c.t)
        if c.len > 0 then
            ev[#ev + 1] = c.t
            ev[#ev + 1] = c.t + c.len
            stepN(c.len, true)
            h = false
        else
            ev[#ev + 1] = c.t
            h = not h
        end
        saveAnchor(h)
        local nf = startFrame(h)
        nf.setupDepth = c.setup and ((f.setupDepth or 0) + 1) or 0
        return nf
    end

    local function result(status, extra)
        local r = {status = status, ev = copyList(bestEv), tick = maxTick, rej = rej, stats = stats, cost = {step = tStep, restore = tRs, save = tCp}}
        if extra then for k, v in pairs(extra) do r[k] = v end end
        return r
    end

    ensureAt(opt.tick)                       -- start from the phase's own checkpoint, not from whatever the last phase left behind
    local frames = {startFrame(#ev % 2 == 1)}
    logLine(string.format("first run ends at tick %d: %s (mode %s, x %.1f, y %.1f)", frames[1].D, tostring(frames[1].status), tostring(frames[1].mode), frames[1].x or 0, frames[1].y or 0))
    while true do
        if P.stop then return result("stopped") end
        local now = os.clock()
        if now > limit then return result("budget") end
        if stats.evals - lastGain > stallEvals then return result("dead") end
        if now - lastYield > slice then task.wait(); lastYield = os.clock() end
        if now - lastNote > 3 then
            lastNote = now
            local pct = opt.endX and opt.endX > 0 and string.format("%d%% | ", math.min(99, math.floor((tickOf(state) and maxTick * 1.3 or 0) / opt.endX * 100))) or ""
            notify("pathfinder", string.format("%s%.1fs into the level | %d clicks | %d tries | %.0fs", pct, maxTick / 240, #bestEv // 2, stats.evals, now - t0), 3)
            logLine(string.format("plan tick %d clicks %d evals %d restores %d saves %d | step %.2f restore %.2f save %.2f ms", maxTick, #bestEv // 2, stats.evals,
                stats.restores, stats.saves, (tStep or 0) * 1000, (tRs or 0) * 1000, (tCp or 0) * 1000))
        end
        local f = frames[#frames]
        if f.status == "finished" then
            return result("found", {ev = copyList(ev), tick = f.D})
        end
        if not f.cands then
            local hold = HOLD_MODES[state.mode]
            f.cands = scan(f, hold and {0} or tapLens(state.mode), 0, hold and 1 or 2)
            if #f.cands == 0 and not hold then
                f.cands = scan(f, tapLens(state.mode), 1, 2)                       -- the other half of the ticks
                if #f.cands == 0 then f.cands = scan(f, {12, 40}, 0, 2) end
            end
            f.ci = 0
        end
        f.ci = f.ci + 1
        local c = f.cands[f.ci]
        if not c and not f.wide then
            f.wide = true
            local hold = HOLD_MODES[state.mode]
            local cands = scan(f, hold and {0} or tapLens(state.mode), 0, 1, true)
            if #cands == 0 and not hold then cands = scan(f, {12, 40}, 0, 2, true) end
            f.cands, f.ci = cands, 1
            c = cands[1]
        end
        if not c then
            if not f.logged and diagCount < 25 then
                f.logged = true
                diagCount = diagCount + 1
                logLine(string.format("no way out of the frame at tick %d..%d: it ends in %s (mode %s, x %.1f, y %.1f, vy %.2f, gravity %s)", f.T, f.D, tostring(f.status),
                    tostring(f.mode), f.x or 0, f.y or 0, f.vy or 0, tostring(f.grav)))
            end
            frames[#frames] = nil
            if #frames == 0 then return result("dead") end
            local pf = frames[#frames]
            local pc = pf.cands[pf.ci]
            if pc then deadKeys[(pc.t + pc.len) .. "|" .. pc.key] = true end
        else
            frames[#frames + 1] = commit(f, c)
        end
    end
end

local function runSearch(S, endX, bounds, orbs)
    M.Sim.reset(S.state, S.cp0); zeroTimeline(S); setHeld(S, false)
    local startMode = S.state.mode
    local gap = cfg.maxCps > 0 and math.max(1, math.ceil(240 / cfg.maxCps)) or 1
    local deadline = os.clock() + cfg.budget
    local base = {strict = cfg.strict, startMode = startMode, ev = {}, tick = 0, cp = S.cp0, endX = endX, deadline = deadline, bounds = bounds, gap = gap, orbs = orbs}
    local r = planPhase(S, base)
    logLine(string.format("search: %s, tick %d, %d clicks, %d tries, %d restores", r.status, r.tick, #r.ev // 2, r.stats.evals, r.stats.restores))
    if r.status == "found" or r.status == "stopped" or r.status == "budget" then return r end
    if cfg.strict and r.rej then
        -- every way through this stretch touches a portal that changes the mode, so it isn't a bait here: carry on past it
        notify("pathfinder", string.format("no route stays in the starting mode past %.1fs, letting it change mode there", r.rej.tick / 240), 4)
        local opt2 = {strict = false, startMode = startMode, ev = r.rej.ev, tick = r.rej.tick, cp = r.rej.cp, endX = endX, deadline = deadline, bounds = bounds, gap = gap, orbs = orbs}
        local r2 = planPhase(S, opt2)
        logLine(string.format("relaxed search: %s, tick %d, %d clicks, %d tries", r2.status, r2.tick, #r2.ev // 2, r2.stats.evals))
        if r2.status == "found" or r2.tick > r.tick then return r2 end
    end
    return r
end

-- plays a toggle list tick by tick from the start and records the line the macro will be checked against
local function replay(S, ev, ticks)
    M.Sim.reset(S.state, S.cp0); zeroTimeline(S); setHeld(S, false)
    local tx, ty = {}, {}
    local lastIdx = 0
    local lastYield = os.clock()
    for _ = 1, ticks + 600 do
        local k = math.floor((S.state.tick or 0) + 0.5)
        if k >= ticks then break end
        if k % TRS == 0 and k // TRS + 1 > lastIdx then
            lastIdx = k // TRS + 1
            tx[lastIdx], ty[lastIdx] = round3(S.state.x), round3(S.state.y)
        end
        S.layer:steps(TICKLEN, {{TOKEN, "jump", heldAt(ev, k)}})
        if S.state.dead then return false, tx, ty, k end
        if finished(S) then return true, tx, ty, k + 1 end
        if os.clock() - lastYield > 0.01 then task.wait(); lastYield = os.clock() end
    end
    return finished(S), tx, ty, ticks
end

-- plays the macro back through the same hook the real game uses, with uneven frame lengths like a phone has
local function verifyJitter(S, m)
    local ctx = newCtx()
    ctx.state, ctx.play, ctx.macro = S.state, true, m
    ctx.onDesync = function() ctx.desyncs = ctx.desyncs + 1 end
    R.ctxs[S.tl] = ctx
    R.verifying = true
    installHooks()
    M.Sim.reset(S.state, S.cp0); zeroTimeline(S); setHeld(S, false)
    local rng = 987654321
    local lastYield = os.clock()
    for _ = 1, (m.ticks + 600) // 3 + 50 do
        rng = (rng * 1103515245 + 12345) % 2147483648
        local n = 3 + (rng // 65536) % 3
        local jit = ((rng // 8) % 1000) / 1000 * 0.6 - 0.3
        S.layer:steps((n + jit) * TICKLEN, nil)
        if S.state.dead or finished(S) then break end
        if os.clock() - lastYield > 0.01 then task.wait(); lastYield = os.clock() end
    end
    R.ctxs[S.tl] = nil
    R.verifying = false
    if not R.live.rec and not R.live.play then removeHooks() end
    return (finished(S) and not S.state.dead), ctx.maxDrift, ctx.desyncs
end

-- is the private simulation the same game as the live one? plays the inputs of the live attempt (kept by the always-on tracker, from
-- tick 0) through the private sim and compares the player's x/y every TRS ticks. a mismatch means a search would be solving some
-- other game (what happened on Congregation). returns "ok" | "mismatch" | "nodata" and a table with the details
local function calibrate(S)
    local t = R.live.trk
    if not t or not t.valid or (t.trN or 0) < 12 then return "nodata", {samples = t and t.trN or 0} end
    local ev = copyList(t.ev)
    local upto = math.floor(t.endTick)
    if #ev % 2 == 1 then ev[#ev + 1] = upto + 2 end
    local m = {v = 3, key = "calibrate", name = "calibrate", src = "live", ticks = upto, ev = ev, trStep = TRS, tx = {}, ty = {}}
    for i = 1, t.trN do m.tx[i], m.ty[i] = t.tx[i], t.ty[i] end
    local ctx = newCtx()
    ctx.state, ctx.play, ctx.macro = S.state, true, m
    ctx.onDesync = function() ctx.desyncs = ctx.desyncs + 1 end
    R.ctxs[S.tl] = ctx
    R.verifying = true
    installHooks()
    M.Sim.reset(S.state, S.cp0); zeroTimeline(S); setHeld(S, false)
    local rng, lastYield = 24680135, os.clock()
    for _ = 1, upto // 3 + 60 do
        if (tickOf(S.state) or 0) >= upto or S.state.dead or finished(S) or ctx.firstBad then break end
        rng = (rng * 1103515245 + 12345) % 2147483648
        local n = 3 + (rng // 65536) % 3
        local jit = ((rng // 8) % 1000) / 1000 * 0.6 - 0.3
        S.layer:steps((n + jit) * TICKLEN, nil)
        if os.clock() - lastYield > 0.01 then task.wait(); lastYield = os.clock() end
    end
    R.ctxs[S.tl] = nil
    R.verifying = false
    if not R.live.rec and not R.live.play then removeHooks() end
    local k = tickOf(S.state) or 0
    local info = {samples = t.trN, upto = upto, tick = k, maxDrift = ctx.maxDrift, bad = ctx.firstBad}
    if ctx.firstBad then return "mismatch", info end
    if S.state.dead and k < upto - 8 then info.diedEarly = true; return "mismatch", info end
    return "ok", info
end

local function resetToStart(S)
    M.Sim.reset(S.state, S.cp0); zeroTimeline(S); setHeld(S, false)
end

-- builds the private sim. the level can be copied three ways (isolated, shallow, no pointer): take the first one that passes the self
-- test AND reproduces the live attempt (when there is one), because a copy that drops some runtime cache can miss things like
-- teleport portals. returns sim, why, calibration result ("ok" | "nodata" | "mismatch" | nil when the check is off), details
local function pickSim()
    local why, firstBad
    for _, a in ipairs({{true, true}, {true, false}, {false, false}}) do
        local s, e = buildSim(a[1], a[2])
        if not s then
            logLine("build failed (iso " .. tostring(a[2]) .. "): " .. tostring(e))
            why = e
        else
            s.cp0 = M.Sim.checkpoint(s.state)
            local ok, reason = selfTest(s)
            if not ok then
                logLine("self test failed (" .. tostring(reason) .. ") with pointer " .. tostring(a[1]) .. ", isolated " .. tostring(a[2]))
                why = reason
            else
                resetToStart(s)
                local cal, d
                if cfg.verify then
                    cal, d = calibrate(s)
                    resetToStart(s)
                end
                if cal ~= "mismatch" then
                    logLine("private sim ready, isolated level copy: " .. tostring(a[2]) .. ", pointer " .. tostring(a[1]))
                    return s, nil, cal, d
                end
                logLine(string.format("this copy (pointer %s, isolated %s) leaves the live run at tick %s, trying the next way of copying the level", tostring(a[1]), tostring(a[2]), tostring(d.bad and d.bad.k or d.tick)))
                firstBad = firstBad or d
            end
        end
    end
    if firstBad then return nil, "does not match the live game", "mismatch", firstBad end
    return nil, why
end

local function pfMain()
    if not loadPF() then notify("pathfinder", "couldn't load the game's modules", 5); return end
    local live = M.CR.layer
    if type(live) ~= "table" or type(live.level) ~= "table" then notify("pathfinder", "open a level first (you have to be inside it)", 5); return end
    if R.lvl ~= live.level or not L.info then
        local okI, inf = pcall(levelInfo, live.level)
        L.info = okI and inf or {key = "level_unknown", name = "unknown level", fp = "00000000"}
    end
    local info = L.info
    local S, why, cal, d = pickSim()
    if not S then
        if cal == "mismatch" and d then
            local b = d.bad
            local msg
            if b then
                msg = string.format("the private simulation does not match your live game at %.2fs (live %.1f, %.1f vs private %.1f, %.1f), a search would be wrong", b.k / 240, b.ex, b.ey, b.x, b.y)
            else
                msg = string.format("the private simulation died at %.2fs but your live run was still alive, a search would be wrong", d.tick / 240)
            end
            logLine(string.format("calibrate: %s | samples %d, compared up to tick %d", msg, d.samples, d.upto))
            notify("pathfinder", msg .. ". press copy log and send it to me (the verify switch turns this check off)", 14)
            return
        end
        notify("pathfinder", "couldn't get a trustworthy private simulation (" .. tostring(why) .. "), so a search can't be trusted on this level", 8)
        return
    end
    if cal == "nodata" then
        logLine("calibrate: no live data from the start of an attempt (samples " .. tostring(d and d.samples) .. ")")
        notify("pathfinder", "no live run from the very start to check the private simulation against (play the level from the start for a second first). searching anyway, the result may not match your game", 9)
    elseif cal == "ok" then
        logLine(string.format("calibrate: private simulation matches the live game for %.1fs (%d samples, max diff %.2f)", d.upto / 240, d.samples, d.maxDrift))
        notify("pathfinder", string.format("private simulation matches your live game for %.1fs", d.upto / 240), 4)
    end
    local bounds = cfg.bounds and levelBounds(S.level) or nil
    notify("pathfinder", string.format("searching %s (mode %s)", info.name, tostring(S.state.mode)), 4)
    local endX = endXOf()
    local orbList = levelOrbs(S.level)
    logLine("orbs found in the level: " .. #orbList)
    local res = runSearch(S, endX, bounds, orbList)
    if res.status == "found" then
        local ev = res.ev
        if #ev % 2 == 1 then ev[#ev + 1] = res.tick end
        local fin, tx, ty, endTick = replay(S, ev, res.tick + 8)
        local okJ, drift = false, 0
        local m = {v = 3, key = info.key, name = info.name, src = "pathfinder", ticks = endTick, ev = ev, trStep = TRS, tx = tx, ty = ty}
        if fin then okJ, drift = verifyJitter(S, m) end
        m.verified = fin and okJ
        if not m.verified then
            -- never call this a result: the route did not survive being played back, so it can't be trusted
            m.partial = true
            saveMacro(m, true, function(ok)
                notify("pathfinder", string.format("found a route but it FAILED the replay check (%s), so it is not a usable macro. saved as a partial so you can see it. press copy log and send it to me", fin and "uneven frame test" or "per tick replay"), 12)
            end)
            return
        end
        if L.info and L.info.key == info.key then R.live.macro = m end
        saveMacro(m, false, function(ok)
            notify("pathfinder", string.format("PATH FOUND: %d clicks, %.1fs. replay ok, uneven frame test ok (drift %.2f). %s", #ev // 2, endTick / 240, drift or 0,
                ok and "saved, turn on play macro (practice mode)" or "couldn't save the file"), 10)
        end)
        return
    end
    local why2 = res.status == "dead" and "every route dies" or (res.status == "budget" and "ran out of time" or "stopped")
    local msg = string.format("no full path (%s), furthest %.1fs into the level%s", why2, res.tick / 240, endX and string.format(" (about %d%%)", math.min(99, math.floor(res.tick * 1.3 / endX * 100))) or "")
    if cfg.partial and res.ev and #res.ev > 0 then
        local ev = copyList(res.ev)
        if #ev % 2 == 1 then ev[#ev + 1] = res.tick end
        local fin, tx, ty, endTick = replay(S, ev, res.tick + 8)
        local m = {v = 3, key = info.key, name = info.name, src = "pathfinder", partial = true, ticks = endTick, ev = ev, trStep = TRS, tx = tx, ty = ty}
        saveMacro(m, true, function(ok) notify("pathfinder", msg .. (ok and ", saved the furthest run as a partial macro" or ""), 10) end)
    else
        notify("pathfinder", msg, 10)
    end
end

function R.startPathfinder()
    if P.running then notify("pathfinder", "already searching", 3); return end
    P.running, P.stop = true, false
    task.spawn(function()
        local ok, err = xpcall(pfMain, function(e) return tostring(e) end)
        P.running = false
        if not ok then
            logLine("pathfinder error: " .. tostring(err))
            notify("pathfinder", "error: " .. tostring(err):sub(1, 170), 9)
        end
    end)
end

-- ---- dump for claude ----
-- one button that collects what is needed to build the trajectory overlay and to look at moving parts without guessing: the live
-- state, the level layout, camera / renderer clues, the game's gui tree and a motion sample (gui positions against the player's x/y a
-- moment apart). writes gdmacros/_dump_<level>.txt (everything) and copies a shorter version to the clipboard. read only, it changes
-- nothing in the game, and every section is pcall'd so one odd structure can't take the rest down
do
    local tof = typeof or type
    local H = {}
    local WRAP = 110
    local PAT = {"camera", "cam", "render", "view", "screen", "scale", "zoom", "gui", "frame", "root", "canvas", "display", "container",
        "draw", "sprite", "pool", "offset", "origin", "world", "shake"}
    -- orbs are verified, the rest are gd's usual ids (marked with ?) and only used to pick which objects get listed
    local NAMES = {
        [36] = "yellow orb", [84] = "blue orb", [141] = "pink orb", [1022] = "green orb", [1330] = "black orb", [1333] = "red orb",
        [1594] = "spider orb", [1704] = "green dash orb", [1751] = "pink dash orb", [3027] = "custom orb",
        [35] = "yellow pad?", [67] = "blue pad?", [140] = "pink pad?", [1332] = "red pad?",
        [12] = "cube portal?", [13] = "ship portal?", [47] = "ball portal?", [111] = "ufo portal?", [660] = "wave portal?",
        [745] = "robot portal?", [1331] = "spider portal?", [1933] = "swing portal?",
        [10] = "gravity normal?", [11] = "gravity flip?", [2926] = "gravity toggle?", [99] = "size normal?", [101] = "size mini?",
        [45] = "mirror on?", [46] = "mirror off?", [286] = "dual on?", [287] = "dual off?", [747] = "teleport in?", [749] = "teleport out?",
        [200] = "speed 0.5x?", [201] = "speed 1x?", [202] = "speed 2x?", [203] = "speed 3x?", [1334] = "speed 4x?",
    }

    -- ---- formatting ----
    function H.less(a, b)
        local na, nb = type(a) == "number", type(b) == "number"
        if na and nb then return a < b end
        if na ~= nb then return na end
        return tostring(a) < tostring(b)
    end

    function H.num(v)
        if v ~= v then return "nan" end
        if v == math.huge then return "inf" end
        if v == -math.huge then return "-inf" end
        if v == math.floor(v) and math.abs(v) < 1e15 then return string.format("%.0f", v) end
        if math.abs(v) < 1 then return string.format("%.6g", v) end
        local s = string.format("%.4f", v):gsub("0+$", ""):gsub("%.$", "")
        return s
    end

    function H.num1(v) return string.format("%.1f", v) end

    function H.id(v)
        if type(v) == "number" then return H.num(v) end
        return tostring(v)
    end

    function H.str(v, n)
        n = n or 60
        local s = tostring(v):gsub("%c", " ")
        if #s > n then s = s:sub(1, n) .. "..." end
        return "\"" .. s .. "\""
    end

    function H.keyName(k)
        if type(k) == "string" then return k end
        return "[" .. tostring(k) .. "]"
    end

    function H.get(t, k)
        local ok, v = pcall(function() return t[k] end)
        if ok then return v end
        return nil
    end

    -- a value as text when it is a scalar or a roblox datatype (Vector2, UDim2 ...), nil for tables, functions and instances
    function H.scalar(v)
        local ty = tof(v)
        if ty == "number" then return H.num(v) end
        if ty == "boolean" then return tostring(v) end
        if ty == "string" then return H.str(v, 48) end
        if ty == "nil" or ty == "table" or ty == "function" or ty == "Instance" or ty == "thread"
            or ty == "RBXScriptSignal" or ty == "RBXScriptConnection" then return nil end
        local ok, s = pcall(tostring, v)
        if ok then return ty .. ":" .. (tostring(s):gsub("%c", " ")) end
        return nil
    end

    function H.kindOf(v)
        local ty = tof(v)
        if ty == "table" then
            local n = 0
            for _ in pairs(v) do
                n = n + 1
                if n >= 5000 then break end
            end
            return "table(" .. n .. (n >= 5000 and "+" or "") .. ")"
        elseif ty == "Instance" then
            local ok, d = pcall(function() return v.ClassName .. " " .. v:GetFullName() end)
            return "Instance " .. (ok and tostring(d) or "?")
        end
        return ty
    end

    function H.wrap(tokens, ind, w)
        local out, cur = {}, ""
        for _, tk in ipairs(tokens) do
            if cur == "" then
                cur = tk
            elseif #cur + #tk + 1 > w then
                out[#out + 1] = ind .. cur
                cur = tk
            else
                cur = cur .. " " .. tk
            end
        end
        if cur ~= "" then out[#out + 1] = ind .. cur end
        return out
    end

    -- the fields of a table as lines: scalars as k=v, everything else as k:kind
    function H.fields(t, ind, cap)
        local keys, cut = {}, false
        for k in pairs(t) do
            if #keys >= (cap or 300) then cut = true; break end
            keys[#keys + 1] = k
        end
        table.sort(keys, H.less)
        local sc, ot = {}, {}
        for _, k in ipairs(keys) do
            local v = t[k]
            local s = H.scalar(v)
            if s then sc[#sc + 1] = H.keyName(k) .. "=" .. s
            else ot[#ot + 1] = H.keyName(k) .. ":" .. H.kindOf(v) end
        end
        local out = H.wrap(sc, ind, WRAP)
        if #ot > 0 then
            out[#out + 1] = ind .. "other fields:"
            for _, l in ipairs(H.wrap(ot, ind .. "  ", WRAP)) do out[#out + 1] = l end
        end
        if cut then out[#out + 1] = ind .. "(more fields not shown)" end
        return out
    end

    -- function names that live in the metatable's __index (class style objects keep their methods there)
    function H.methods(t)
        local ok, mt = pcall(getmetatable, t)
        if not ok or type(mt) ~= "table" then return nil end
        local idx = rawget(mt, "__index")
        if type(idx) ~= "table" then return nil end
        local names = {}
        for k, v in pairs(idx) do
            if type(k) == "string" and type(v) == "function" then names[#names + 1] = k end
            if #names >= 120 then break end
        end
        table.sort(names)
        return names
    end

    function H.matches(k)
        local l = tostring(k):lower()
        for _, p in ipairs(PAT) do
            if l:find(p, 1, true) then return true end
        end
        return false
    end

    -- a table, then (down to maxDepth) every table field whose name looks like camera / renderer / view stuff
    function H.deep(out, label, t, depth, maxDepth, seen)
        if seen[t] or #out > 600 then return end
        seen[t] = true
        local ind = string.rep("  ", depth)
        out[#out + 1] = ind .. label .. ":"
        for _, l in ipairs(H.fields(t, ind .. "  ", 200)) do out[#out + 1] = l end
        local m = H.methods(t)
        if m and #m > 0 then
            out[#out + 1] = ind .. "  methods:"
            for _, l in ipairs(H.wrap(m, ind .. "    ", WRAP)) do out[#out + 1] = l end
        end
        if depth >= maxDepth then return end
        local keys = {}
        for k, v in pairs(t) do
            if type(k) == "string" and tof(v) == "table" and H.matches(k) then keys[#keys + 1] = k end
            if #keys >= 40 then break end
        end
        table.sort(keys)
        for _, k in ipairs(keys) do H.deep(out, label .. "." .. k, t[k], depth + 1, maxDepth, seen) end
    end

    -- one line about a table's size and what its first entry looks like
    function H.shape(t)
        local n = 0
        for _ in pairs(t) do
            n = n + 1
            if n >= 20000 then break end
        end
        local arr = #t
        local s = "table n=" .. n .. (arr > 0 and (" array=" .. arr) or "")
        local first
        if arr > 0 then
            first = t[1]
        else
            local keys, toks = {}, {}
            for k in pairs(t) do
                keys[#keys + 1] = k
                if #keys >= 8 then break end
            end
            table.sort(keys, H.less)
            for _, k in ipairs(keys) do toks[#toks + 1] = H.keyName(k) .. ":" .. (H.scalar(t[k]) or H.kindOf(t[k])) end
            if #toks > 0 then s = s .. " keys: " .. table.concat(toks, " ") end
            if keys[1] ~= nil then first = t[keys[1]] end
        end
        if tof(first) == "table" then
            local ks, toks = {}, {}
            for k in pairs(first) do
                ks[#ks + 1] = k
                if #ks >= 14 then break end
            end
            table.sort(ks, H.less)
            for _, k in ipairs(ks) do toks[#toks + 1] = H.keyName(k) .. "=" .. (H.scalar(first[k]) or H.kindOf(first[k])) end
            s = s .. " | first: " .. table.concat(toks, " ")
        elseif first ~= nil then
            s = s .. " | first: " .. (H.scalar(first) or H.kindOf(first))
        end
        return s
    end

    -- ---- gui helpers (every read is guarded, a property that does not exist on a class just comes back nil) ----
    function H.prop(inst, name)
        local ok, v = pcall(function() return inst[name] end)
        if ok then return v end
        return nil
    end

    function H.isA(inst, cls)
        local ok, r = pcall(function() return inst:IsA(cls) end)
        return ok and r == true
    end

    function H.kids(inst)
        local ok, k = pcall(function() return inst:GetChildren() end)
        if ok and type(k) == "table" then return k end
        return {}
    end

    function H.pos(inst)
        local p = H.prop(inst, "AbsolutePosition")
        if p == nil then return nil end
        local ok, x, y = pcall(function() return p.X, p.Y end)
        if ok and type(x) == "number" and type(y) == "number" then return x, y end
        return nil
    end

    function H.xy(v)
        if v == nil then return "?" end
        local ok, s = pcall(function() return H.num1(v.X) .. "," .. H.num1(v.Y) end)
        return ok and s or "?"
    end

    function H.nodeLine(inst, depth, nk)
        local cls = tostring(H.prop(inst, "ClassName") or "?")
        local nm = tostring(H.prop(inst, "Name") or "?"):gsub("%c", " "):sub(1, 30)
        local bits = {string.rep("  ", depth) .. cls .. " " .. nm}
        if cls == "ScreenGui" then
            bits[#bits + 1] = "enabled=" .. tostring(H.prop(inst, "Enabled"))
            bits[#bits + 1] = "order=" .. tostring(H.prop(inst, "DisplayOrder"))
            bits[#bits + 1] = "ignoreInset=" .. tostring(H.prop(inst, "IgnoreGuiInset"))
        end
        local px, py = H.pos(inst)
        if px then
            bits[#bits + 1] = "pos=" .. H.num1(px) .. "," .. H.num1(py)
            bits[#bits + 1] = "size=" .. H.xy(H.prop(inst, "AbsoluteSize"))
            if H.prop(inst, "Visible") == false then bits[#bits + 1] = "hidden" end
        elseif cls == "ScreenGui" then
            bits[#bits + 1] = "size=" .. H.xy(H.prop(inst, "AbsoluteSize"))
        end
        if cls == "TextLabel" or cls == "TextButton" then
            local tx = H.prop(inst, "Text")
            if type(tx) == "string" and tx ~= "" then bits[#bits + 1] = H.str(tx, 24) end
        elseif cls == "ImageLabel" or cls == "ImageButton" then
            local im = H.prop(inst, "Image")
            if type(im) == "string" and im ~= "" then bits[#bits + 1] = "img=" .. im:sub(1, 36) end
        end
        if nk and nk > 0 then bits[#bits + 1] = "kids=" .. nk end
        return table.concat(bits, " ")
    end

    -- depth first, first 14 children of every node, budget = how many lines this gui may still use
    function H.probe(out, inst, depth, budget)
        if budget.n <= 0 then return end
        local kids = H.kids(inst)
        budget.n = budget.n - 1
        out[#out + 1] = H.nodeLine(inst, depth, #kids)
        if #kids > 14 then
            local hist, order, toks = {}, {}, {}
            for _, k in ipairs(kids) do
                local c = tostring(H.prop(k, "ClassName") or "?")
                if not hist[c] then hist[c] = 0; order[#order + 1] = c end
                hist[c] = hist[c] + 1
            end
            for _, c in ipairs(order) do toks[#toks + 1] = c .. "x" .. hist[c] end
            out[#out + 1] = string.rep("  ", depth) .. "  children by class: " .. table.concat(toks, " ")
            budget.n = budget.n - 1
        end
        if depth >= 5 then return end
        for i = 1, math.min(14, #kids) do
            if budget.n <= 0 then break end
            H.probe(out, kids[i], depth + 1, budget)
        end
    end

    -- gui objects with 30 or more children (down to depth 4): the likely world roots / sprite pools, to sample while the player moves
    function H.findContainers(pg)
        local found, visited = {}, 0
        local function walk(inst, depth)
            if visited >= 6000 then return end
            visited = visited + 1
            local kids = H.kids(inst)
            if depth >= 1 and #kids >= 30 and H.pos(inst) then found[#found + 1] = {inst = inst, n = #kids, kids = kids} end
            if depth < 4 then
                for _, k in ipairs(kids) do walk(k, depth + 1) end
            end
            if visited % 400 == 0 then task.wait() end
        end
        for _, g in ipairs(H.kids(pg)) do
            if H.isA(g, "ScreenGui") then walk(g, 0) end
        end
        table.sort(found, function(a, b) return a.n > b.n end)
        local res = {}
        for i = 1, math.min(10, #found) do
            local c = found[i]
            local ok, name = pcall(function() return c.inst:GetFullName() end)
            c.path = ok and tostring(name) or "?"
            local n, seenIdx = #c.kids, {}
            c.pick = {}
            for _, idx in ipairs({1, 2, 3, n // 4, n // 2, n}) do
                if idx >= 1 and idx <= n and not seenIdx[idx] then
                    seenIdx[idx] = true
                    local kid = c.kids[idx]
                    c.pick[#c.pick + 1] = {inst = kid, idx = idx, name = tostring(H.prop(kid, "Name") or "?"):sub(1, 24),
                        cls = tostring(H.prop(kid, "ClassName") or "?"), size = H.xy(H.prop(kid, "AbsoluteSize"))}
                end
            end
            c.kids = nil
            res[#res + 1] = c
        end
        return res
    end

    -- ---- sections ----
    function H.secState(out, lyr, info)
        local CR = M.CR
        out[#out + 1] = "version " .. VERSION .. " | level " .. tostring(info.name) .. " | key " .. tostring(info.key) .. " | id " .. tostring(info.id) .. " | fp " .. tostring(info.fp)
        out[#out + 1] = "live state (CR.layer.state):"
        for _, l in ipairs(H.fields(lyr.state, "  ", 300)) do out[#out + 1] = l end
        local ok, snap = pcall(CR.snapshot)
        if ok and type(snap) == "table" then
            out[#out + 1] = "CR.snapshot():"
            for _, l in ipairs(H.fields(snap, "  ", 100)) do out[#out + 1] = l end
            for _, k in ipairs({"classicEnd", "inputTiming"}) do
                if type(snap[k]) == "table" then
                    out[#out + 1] = "  snapshot." .. k .. ":"
                    for _, l in ipairs(H.fields(snap[k], "    ", 60)) do out[#out + 1] = l end
                end
            end
        else
            out[#out + 1] = "CR.snapshot() failed: " .. tostring(snap):sub(1, 120)
        end
        local cs = H.get(lyr, "checkpointState")
        if type(cs) == "table" then
            out[#out + 1] = "layer.checkpointState:"
            for _, l in ipairs(H.fields(cs, "  ", 80)) do out[#out + 1] = l end
        end
        out[#out + 1] = "CR module fields:"
        for _, l in ipairs(H.fields(CR, "  ", 120)) do out[#out + 1] = l end
        local live = R.live
        local trk = live.trk
        if trk then
            local evs = {}
            for i = 1, math.min(#trk.ev, 30) do evs[i] = H.num(trk.ev[i]) end
            out[#out + 1] = "tracker: attempt " .. tostring(trk.attempt) .. " valid " .. tostring(trk.valid) .. " endTick " .. H.num(trk.endTick or 0)
                .. " samples " .. tostring(trk.trN) .. " toggles " .. #trk.ev .. " first: " .. table.concat(evs, ",")
        else
            out[#out + 1] = "tracker: nothing yet (it starts at tick 0 of an attempt)"
        end
        out[#out + 1] = string.format("macro: rec %s play %s desyncs %d max drift %.2f | hooks %s | practice %s", tostring(live.rec), tostring(live.play),
            live.desyncs, live.maxDrift, tostring(R.hooked), tostring(R.isPractice))
    end

    function H.secLevel(out, lyr)
        local lvl = lyr.level
        out[#out + 1] = "level fields:"
        for _, l in ipairs(H.fields(lvl, "  ", 300)) do out[#out + 1] = l end
        local seen = {}
        for _, name in ipairs({"settings", "header", "meta"}) do
            local v = H.get(lvl, name)
            if type(v) == "table" then H.deep(out, "level." .. name, v, 0, 1, seen) end
        end
        for _, name in ipairs({"startPositions", "startPos", "startPoints"}) do
            local v = H.get(lvl, name)
            if type(v) == "table" then
                out[#out + 1] = "#level." .. name .. " = " .. #v
                if type(v[1]) == "table" then
                    out[#out + 1] = "  first:"
                    for _, l in ipairs(H.fields(v[1], "    ", 40)) do out[#out + 1] = l end
                end
            end
        end
        for _, h in ipairs({{"level", lvl}, {"layer", lyr}, {"state", lyr.state}}) do
            local v = H.get(h[2], "activeStartPos")
            if type(v) == "table" then
                out[#out + 1] = h[1] .. ".activeStartPos:"
                for _, l in ipairs(H.fields(v, "  ", 40)) do out[#out + 1] = l end
            elseif v ~= nil then
                out[#out + 1] = h[1] .. ".activeStartPos = " .. tostring(v)
            end
        end
        out[#out + 1] = "shapes of the level's table fields (the object store is in the objects section):"
        local keys = {}
        for k, v in pairs(lvl) do
            if type(k) == "string" and type(v) == "table" then keys[#keys + 1] = k end
            if #keys >= 60 then break end
        end
        table.sort(keys)
        local store = findStore(lvl)
        for _, k in ipairs(keys) do
            if lvl[k] ~= store then out[#out + 1] = "  " .. k .. ": " .. H.shape(lvl[k]) end
        end
    end

    function H.secObjects(out, extra, lvl)
        local store = findStore(lvl)
        if not store then
            out[#out + 1] = "no columnar object store found"
            local objs = H.get(lvl, "objects")
            if type(objs) == "table" then out[#out + 1] = "level.objects: " .. H.shape(objs) end
            return
        end
        local n = store.n
        out[#out + 1] = "object store: n = " .. H.num(n)
        local names = {}
        for k in pairs(store) do
            if type(k) == "string" then names[#names + 1] = k end
        end
        table.sort(names)
        for _, k in ipairs(names) do
            local v = store[k]
            if type(v) == "table" then
                local smp = {}
                for i = 1, 3 do smp[#smp + 1] = (v[i] ~= nil) and (H.scalar(v[i]) or H.kindOf(v[i])) or "nil" end
                out[#out + 1] = "  column " .. k .. ": len " .. #v .. " first: " .. table.concat(smp, ",")
            else
                out[#out + 1] = "  field " .. k .. " = " .. (H.scalar(v) or H.kindOf(v))
            end
        end
        local counts, ids, sp = {}, {}, {}
        local minX, maxX, minY, maxY = 1e18, -1e18, 1e18, -1e18
        for i = 1, n do
            local id = store.id[i]
            if id ~= nil then
                if not counts[id] then counts[id] = 0; ids[#ids + 1] = id end
                counts[id] = counts[id] + 1
                local x, y = tonumber(store.x[i]), tonumber(store.y[i])
                if x then
                    if x < minX then minX = x end
                    if x > maxX then maxX = x end
                end
                if y then
                    if y < minY then minY = y end
                    if y > maxY then maxY = y end
                end
                if NAMES[id] and #sp < 400 and x and y then sp[#sp + 1] = {id = id, x = x, y = y} end
            end
            if i % 8000 == 0 then task.wait() end
        end
        table.sort(ids, H.less)
        out[#out + 1] = string.format("distinct ids %d | x %s to %s | y %s to %s", #ids, H.num(minX), H.num(maxX), H.num(minY), H.num(maxY))
        local byCount = {}
        for i, id in ipairs(ids) do byCount[i] = id end
        table.sort(byCount, function(a, b)
            if counts[a] ~= counts[b] then return counts[a] > counts[b] end
            return H.less(a, b)
        end)
        local toks = {}
        for i = 1, math.min(60, #byCount) do toks[#toks + 1] = H.id(byCount[i]) .. ":" .. counts[byCount[i]] end
        out[#out + 1] = "top ids by count (id:count):"
        for _, l in ipairs(H.wrap(toks, "  ", WRAP)) do out[#out + 1] = l end
        toks = {}
        for _, id in ipairs(ids) do toks[#toks + 1] = H.id(id) .. ":" .. counts[id] end
        out[#out + 1] = "every id (id:count):"
        for _, l in ipairs(H.wrap(toks, "  ", WRAP)) do out[#out + 1] = l end
        table.sort(sp, function(a, b)
            if a.x ~= b.x then return a.x < b.x end
            return H.less(a.id, b.id)
        end)
        local legend, seenL = {}, {}
        toks = {}
        for _, o in ipairs(sp) do
            toks[#toks + 1] = H.id(o.id) .. "@" .. H.num(o.x) .. "," .. H.num(o.y)
            if not seenL[o.id] then seenL[o.id] = true; legend[#legend + 1] = H.id(o.id) .. "=" .. NAMES[o.id] end
        end
        out[#out + 1] = "orbs, pads and portals (" .. #sp .. (#sp >= 400 and "+" or "") .. ", id@x,y by x, names with ? are gd's usual ids, not verified here):"
        out[#out + 1] = "  legend:"
        for _, l in ipairs(H.wrap(legend, "    ", WRAP)) do out[#out + 1] = l end
        for _, l in ipairs(H.wrap(toks, "  ", WRAP)) do out[#out + 1] = l end
        -- the full file also gets every object: id, x, y and any other plain number / boolean column of the store
        local cols = {}
        for _, k in ipairs(names) do
            local col = store[k]
            if k ~= "n" and k ~= "id" and k ~= "x" and k ~= "y" and type(col) == "table" and #cols < 8 then
                local probe
                for i = 1, n, math.max(1, n // 100) do
                    if col[i] ~= nil then probe = col[i]; break end
                end
                local pt = type(probe)
                if pt == "number" or pt == "boolean" then cols[#cols + 1] = {name = k, col = col} end
            end
        end
        local hdr = {"id", "x", "y"}
        for _, c in ipairs(cols) do hdr[#hdr + 1] = c.name end
        extra[#extra + 1] = "every object, one per line: " .. table.concat(hdr, ",")
        local lim = math.min(n, 60000)
        for i = 1, lim do
            local row = {H.id(store.id[i]), H.num(tonumber(store.x[i]) or 0), H.num(tonumber(store.y[i]) or 0)}
            for _, c in ipairs(cols) do
                local v = c.col[i]
                if type(v) == "number" then row[#row + 1] = H.num(v)
                elseif type(v) == "boolean" then row[#row + 1] = v and "t" or "f"
                else row[#row + 1] = "" end
            end
            extra[#extra + 1] = table.concat(row, ",")
            if i % 6000 == 0 then task.wait() end
        end
        if n > lim then extra[#extra + 1] = "(cut at " .. lim .. " of " .. H.num(n) .. " objects)" end
    end

    function H.secCamera(out, lyr)
        out[#out + 1] = "CR.layer fields (kinds, scalars with values):"
        for _, l in ipairs(H.fields(lyr, "  ", 200)) do out[#out + 1] = l end
        local m = H.methods(lyr)
        if m and #m > 0 then
            out[#out + 1] = "  layer methods:"
            for _, l in ipairs(H.wrap(m, "    ", WRAP)) do out[#out + 1] = l end
        end
        local keys = {}
        for k, v in pairs(lyr) do
            if type(k) == "string" and tof(v) == "table" and H.matches(k) then keys[#keys + 1] = k end
        end
        table.sort(keys)
        local seen = {}
        for _, k in ipairs(keys) do H.deep(out, "layer." .. k, lyr[k], 0, 2, seen) end
        if #keys == 0 then out[#out + 1] = "no table field of the layer has a camera / render / view / screen / scale style name" end
    end

    function H.secGui(out, pg)
        local okC, cam = pcall(function() return workspace.CurrentCamera end)
        if okC and cam then out[#out + 1] = "camera: viewport " .. H.xy(H.prop(cam, "ViewportSize")) .. " fov " .. tostring(H.prop(cam, "FieldOfView")) end
        local okG, a, b = pcall(function() return game:GetService("GuiService"):GetGuiInset() end)
        if okG then out[#out + 1] = "gui inset: top-left " .. H.xy(a) .. " bottom-right " .. H.xy(b) end
        local guis = {}
        for _, g in ipairs(H.kids(pg)) do
            if H.isA(g, "ScreenGui") then
                local ok2, d = pcall(function() return #g:GetDescendants() end)
                guis[#guis + 1] = {inst = g, n = ok2 and d or 0, name = tostring(H.prop(g, "Name"))}
            end
        end
        table.sort(guis, function(x, y) return x.n > y.n end)
        out[#out + 1] = "ScreenGuis in PlayerGui: " .. #guis
        for i, g in ipairs(guis) do
            if i > 40 then break end
            out[#out + 1] = "  " .. g.name .. " (" .. g.n .. " descendants, enabled " .. tostring(H.prop(g.inst, "Enabled")) .. ", order " .. tostring(H.prop(g.inst, "DisplayOrder")) .. ")"
        end
        out[#out + 1] = "tree (depth <= 5, first 14 children per node, 450 lines at most):"
        local left = 450
        for _, g in ipairs(guis) do
            if left <= 0 then break end
            local lname = g.name:lower()
            local per = (g.n >= 100) and 220 or 40
            if lname:find("gdbot", 1, true) or lname:find("fire", 1, true) then per = 8 end
            local bud = {n = math.min(per, left)}
            local start = bud.n
            H.probe(out, g.inst, 0, bud)
            left = left - (start - bud.n)
        end
    end

    -- ---- motion sample ----
    function H.snap(lyr, conts)
        local st = lyr.state
        local s = {t = os.clock(), tick = tickOf(st), x = st.x, y = st.y, dead = st.dead == true, done = st.complete == true, rows = {}}
        for i, c in ipairs(conts) do
            local row = {self = {H.pos(c.inst)}, kids = {}}
            for j, p in ipairs(c.pick) do row.kids[j] = {H.pos(p.inst)} end
            s.rows[i] = row
        end
        return s
    end

    function H.okSamples(s)
        for i = 1, #s do
            if s[i].dead or s[i].done or not s[i].tick or not s[i].x then return false end
            if i > 1 and s[i].tick < s[i - 1].tick + 20 then return false end
        end
        return true
    end

    function H.trace(label, p, w)
        local function pt(q)
            if q and q[1] then return "(" .. H.num1(q[1]) .. "," .. H.num1(q[2]) .. ")" end
            return "(?)"
        end
        local s = "  " .. label .. ": " .. pt(p[1]) .. " " .. pt(p[2]) .. " " .. pt(p[3])
        if p[1] and p[1][1] and p[2] and p[2][1] and p[3] and p[3][1] then
            local d1x, d1y = p[2][1] - p[1][1], p[2][2] - p[1][2]
            local d2x, d2y = p[3][1] - p[2][1], p[3][2] - p[2][2]
            s = s .. " | d " .. H.num1(d1x) .. "," .. H.num1(d1y) .. " then " .. H.num1(d2x) .. "," .. H.num1(d2y)
            if math.abs(w.x1) > 0.5 and math.abs(w.x2) > 0.5 then
                s = s .. " | screen dx per world dx " .. string.format("%.3f", d1x / w.x1) .. " then " .. string.format("%.3f", d2x / w.x2)
            end
            if math.abs(w.y1) > 0.5 and math.abs(w.y2) > 0.5 then
                s = s .. " | screen dy per world dy " .. string.format("%.3f", d1y / w.y1) .. " then " .. string.format("%.3f", d2y / w.y2)
            end
        end
        return s
    end

    function H.motion(out, conts)
        local samples, tries, good = nil, 0, false
        while tries < 4 do
            tries = tries + 1
            local lyr = M.CR and M.CR.layer
            if type(lyr) ~= "table" or type(lyr.state) ~= "table" then out[#out + 1] = "no live level during the sample"; return end
            local t0 = os.clock()
            local k0 = tickOf(lyr.state)
            while os.clock() - t0 < 3 do
                task.wait(0.05)
                local k1 = tickOf(lyr.state)
                if k0 and k1 and k1 > k0 and not lyr.state.dead then break end
                k0 = k1
            end
            samples = {}
            for i = 1, 3 do
                samples[i] = H.snap(lyr, conts)
                if i < 3 then task.wait(0.3) end
            end
            if H.okSamples(samples) then good = true; break end
        end
        out[#out + 1] = (good and "clean sample" or "NOT a clean sample (the level was not running steadily: dead, paused or an attempt restart in between, press the button while it runs)") .. ", tries " .. tries
        for i, s in ipairs(samples) do
            out[#out + 1] = string.format("  s%d: real %.3fs tick %s x %s y %s dead %s", i - 1, s.t - samples[1].t, H.num(s.tick or -1), H.num(s.x or 0), H.num(s.y or 0), tostring(s.dead))
        end
        local w = {x1 = (samples[2].x or 0) - (samples[1].x or 0), y1 = (samples[2].y or 0) - (samples[1].y or 0),
            x2 = (samples[3].x or 0) - (samples[2].x or 0), y2 = (samples[3].y or 0) - (samples[2].y or 0)}
        out[#out + 1] = "  player world delta: s0 to s1 " .. H.num(w.x1) .. "," .. H.num(w.y1) .. " | s1 to s2 " .. H.num(w.x2) .. "," .. H.num(w.y2)
        for i, c in ipairs(conts) do
            out[#out + 1] = "container " .. i .. ": " .. c.path .. " (" .. c.n .. " kids)"
            out[#out + 1] = H.trace("self", {samples[1].rows[i].self, samples[2].rows[i].self, samples[3].rows[i].self}, w)
            for j, p in ipairs(c.pick) do
                out[#out + 1] = H.trace("kid " .. p.idx .. " " .. p.name .. " " .. p.cls .. " size " .. p.size,
                    {samples[1].rows[i].kids[j], samples[2].rows[i].kids[j], samples[3].rows[i].kids[j]}, w)
            end
        end
    end

    -- ---- output ----
    function H.compose(parts, full)
        local out = {}
        for _, p in ipairs(parts) do
            out[#out + 1] = "== " .. p.name .. " =="
            local n = #p.lines
            local cap = (not full) and p.cmax or nil
            if cap and n > cap then
                local a, b = 1, cap
                if p.tail then a, b = n - cap + 1, n end
                out[#out + 1] = "(short version: " .. (n - cap) .. " lines left out, they are in the file)"
                for i = a, b do out[#out + 1] = p.lines[i] end
            else
                for i = 1, n do out[#out + 1] = p.lines[i] end
            end
            if full then
                for _, l in ipairs(p.extra) do out[#out + 1] = l end
            end
        end
        local s = table.concat(out, "\n")
        if not full and #s > 30000 then s = s:sub(1, 30000) .. "\n(cut here, the rest is in the file)" end
        return s
    end

    function H.run()
        if not loadModules() then notify("dump", "couldn't load the game's modules", 5); return end
        local lyr = M.CR.layer
        if type(lyr) ~= "table" or type(lyr.level) ~= "table" or type(lyr.state) ~= "table" then
            notify("dump", "open a level first (you have to be inside it)", 5)
            return
        end
        notify("dump", "collecting, keep the level running for a few seconds", 4)
        local info = L.info
        if R.lvl ~= lyr.level or not info then
            local okI, inf = pcall(levelInfo, lyr.level)
            info = okI and inf or {key = "level_unknown", name = "unknown level", fp = "00000000"}
        end
        local parts = {}
        local function sec(name, cmax, tail, fn)
            local lines, extra = {}, {}
            local ok, err = pcall(fn, lines, extra)
            if not ok then
                lines[#lines + 1] = "section failed: " .. tostring(err):sub(1, 240)
                logLine("dump section " .. name .. " failed: " .. tostring(err))
            end
            parts[name] = {name = name, lines = lines, extra = extra, cmax = cmax, tail = tail}
        end
        local pg
        pcall(function() pg = game:GetService("Players").LocalPlayer:FindFirstChildOfClass("PlayerGui") end)
        sec("state", 90, false, function(out) H.secState(out, lyr, info) end)
        sec("level", 70, false, function(out) H.secLevel(out, lyr) end)
        sec("objects", 40, false, function(out, extra) H.secObjects(out, extra, lyr.level) end)
        sec("camera and renderer clues", 110, false, function(out) H.secCamera(out, lyr) end)
        local conts = {}
        sec("gui tree", 120, false, function(out)
            if not pg then out[#out + 1] = "no PlayerGui found"; return end
            H.secGui(out, pg)
            conts = H.findContainers(pg)
        end)
        sec("motion sample", 80, false, function(out)
            if #conts == 0 then out[#out + 1] = "no gui container with 30 or more children was found (the game may not draw with gui objects)"; return end
            H.motion(out, conts)
        end)
        sec("log", 40, true, function(out)
            for i = math.max(1, #logBuf - 199), #logBuf do out[#out + 1] = logBuf[i] end
        end)
        local sorted = {}
        for _, nm in ipairs({"motion sample", "camera and renderer clues", "gui tree", "state", "level", "objects", "log"}) do sorted[#sorted + 1] = parts[nm] end
        local okD, dateStr = pcall(os.date, "%Y-%m-%d %H:%M:%S")
        local head = "gd dump v1 | script " .. VERSION .. " | " .. (okD and tostring(dateStr) or "?") .. " | level " .. tostring(info.name) .. " | key " .. tostring(info.key)
        local full = head .. "\n" .. H.compose(sorted, true)
        local short = head .. "\n" .. H.compose(sorted, false)
        onMain(function()
            local path = MACRO_DIR .. "/_dump_" .. tostring(info.key) .. ".txt"
            local okW = false
            if writefile then
                ensureDir()
                okW = pcall(writefile, path, full)
            end
            local okC = false
            if setclipboard then okC = pcall(setclipboard, short) end
            logLine(string.format("dump: %s %s, %d chars, short version %d chars, clipboard %s", path, okW and "written" or "NOT written", #full, #short, okC and "ok" or "no"))
            notify("dump", (okW and ("saved " .. path .. " (" .. math.floor(#full / 1024) .. " KB)") or "couldn't write the file")
                .. (okC and ", short version copied, paste it in the chat" or ", couldn't copy (no clipboard)"), 12)
        end)
    end

    function R.startDump()
        if R.dumping then notify("dump", "already collecting", 3); return end
        R.dumping = true
        task.spawn(function()
            local ok, err = xpcall(H.run, function(e) return tostring(e) end)
            R.dumping = false
            if not ok then
                logLine("dump error: " .. tostring(err))
                notify("dump", "error: " .. tostring(err):sub(1, 170), 9)
            end
        end)
    end
end

-- ---- trajectory lines ----
-- mega hack style: two lines from the player, dark green = where you end up if you hold from now, lime = where you end up if you
-- let go now, with the player's hitbox drawn where each line ends. it is the game's own physics run in the private sim, so every
-- orb, pad, portal and speed change counts. the sim is kept in step with your live attempt by feeding it your inputs (the same
-- ones the tracker records), and every few tenths of a second it is rolled forward both ways from where you are right now.
-- needs an attempt that started at tick 0 (no practice respawn), and switches itself off if the sim ever leaves your live line
do
    local T = {pool = {{}, {}}, box = {}, errs = 0}
    local HORIZON = 180
    local COLS = {Color3.fromRGB(0, 140, 40), Color3.fromRGB(110, 255, 60)}
    local atan2 = math.atan2 or function(y, x) return math.atan(y, x) end

    function T.hide()
        if T.hidden then return end
        T.hidden = true
        for li = 1, 2 do
            for _, f in pairs(T.pool[li]) do f.Visible = false end
            local b = T.box[li]
            if b then b.red.Visible = false; b.blue.Visible = false end
        end
    end

    function T.destroy()
        if T.sg then pcall(function() T.sg:Destroy() end) end
        T.sg, T.pool, T.box, T.hidden, T.lines = nil, {{}, {}}, {}, nil, nil
    end

    function T.gui()
        if T.sg then return T.sg end
        local sg = Instance.new("ScreenGui")
        sg.Name = "gdbot_traj"
        sg.IgnoreGuiInset = true
        sg.DisplayOrder = 120
        sg.ResetOnSpawn = false
        local parents = {}
        local okH, h = pcall(function() return gethui and gethui() end)
        if okH and h then parents[#parents + 1] = h end
        parents[#parents + 1] = function() return game:GetService("CoreGui") end
        parents[#parents + 1] = function() return game:GetService("Players").LocalPlayer:FindFirstChildOfClass("PlayerGui") end
        for _, p in ipairs(parents) do
            local par = p
            if type(p) == "function" then
                local ok, v = pcall(p)
                par = ok and v or nil
            end
            if par then
                local ok = pcall(function() sg.Parent = par end)
                if ok and sg.Parent == par then T.sg = sg; return sg end
            end
        end
        return nil
    end

    function T.frame(color, outline)
        local f = Instance.new("Frame")
        f.AnchorPoint = Vector2.new(0.5, 0.5)
        f.Active = false
        f.ZIndex = 10
        f.Visible = false
        if outline then
            f.BackgroundTransparency = 1
            f.BorderSizePixel = 2
            f.BorderColor3 = color
            pcall(function() f.BorderMode = Enum.BorderMode.Inset end)
        else
            f.BorderSizePixel = 0
            f.BackgroundColor3 = color
        end
        f.Parent = T.sg
        return f
    end

    -- ---- the shadow sim ----
    function T.resetShadow(trk)
        local S = T.S
        M.Sim.reset(S.state, S.cp0); zeroTimeline(S); setHeld(S, false)
        local ctx = T.ctx
        ctx.maxDrift, ctx.bad, ctx.desyncs, ctx.firstBad, ctx.injected = 0, 0, 0, nil, -1
        -- the macro's lists are the tracker's own, so toggles and samples recorded after this moment are picked up automatically
        ctx.macro = {v = 3, key = "traj", name = "traj", src = "live", ticks = 1e9, ev = trk.ev, trStep = TRS, tx = trk.tx, ty = trk.ty}
        T.attempt = trk.attempt
    end

    function T.catchUp(target)
        local S = T.S
        R.ctxs[S.tl] = T.ctx
        installHooks()
        local last, guard = os.clock(), 0
        while (tickOf(S.state) or 0) < target and not S.state.dead and not finished(S) and guard < 4000 and cfg.traj do
            guard = guard + 1
            S.layer:steps(1 / 60, nil)
            if T.ctx.firstBad then break end
            if os.clock() - last > 0.008 then task.wait(); last = os.clock() end
        end
        R.ctxs[S.tl] = nil
    end

    function T.rollout()
        local S, trk = T.S, R.live.trk
        local sk = tickOf(S.state) or 0
        local held0 = heldAt(trk.ev, sk - 0.25)
        local cp = M.Sim.checkpoint(S.state)
        local out = {k0 = sk, lines = {}}
        local last = os.clock()
        for li, held in ipairs({true, false}) do
            M.Sim.reset(S.state, cp); zeroTimeline(S); setHeld(S, held0)
            local pts, dead = {{S.state.x, S.state.y}}, false
            for _ = 1, HORIZON // 4 do
                S.layer:steps(1 / 60, {{TOKEN, "jump", held}})
                pts[#pts + 1] = {S.state.x, S.state.y}
                if S.state.dead then dead = true; break end
                if finished(S) then break end
                if os.clock() - last > 0.008 then task.wait(); last = os.clock() end
            end
            out.lines[li] = {pts = pts, dead = dead}
        end
        M.Sim.reset(S.state, cp); zeroTimeline(S); setHeld(S, held0)
        return out
    end

    function T.update()
        if P.running or R.dumping or R.verifying then return end
        if not loadPF() then return end
        local lyr = M.CR.layer
        if type(lyr) ~= "table" or type(lyr.state) ~= "table" or type(lyr.level) ~= "table" then T.lines = nil; return end
        local st, trk = lyr.state, R.live.trk
        local lk = tickOf(st)
        if not lk or st.dead or st.complete then T.lines = nil; return end
        if not trk or not trk.valid then
            T.lines = nil
            if T.hinted ~= (trk and trk.attempt or -1) then
                T.hinted = trk and trk.attempt or -1
                notify("trajectory", "needs an attempt that started at the very beginning of the level (no practice respawn). restart the level", 6)
            end
            return
        end
        if T.level ~= lyr.level or not T.S then
            T.S, T.level = nil, lyr.level
            local S, why, cal, d = pickSim()
            if not S then
                local msg = tostring(why)
                if cal == "mismatch" and d and d.bad then
                    msg = string.format("the private simulation does not match your game at %.2fs (live %.1f, %.1f vs private %.1f, %.1f)", d.bad.k / 240, d.bad.ex, d.bad.ey, d.bad.x, d.bad.y)
                end
                logLine("trajectory: no usable private sim: " .. msg)
                notify("trajectory", "off: " .. msg, 10)
                cfg.traj = false
                return
            end
            T.S, T.ctx, T.attempt = S, newCtx(), nil
            T.ctx.state, T.ctx.play = S.state, true
            T.ctx.onDesync = function() end
        end
        if T.attempt ~= trk.attempt or (tickOf(T.S.state) or 0) > lk then
            T.resetShadow(trk)
            T.warned = nil
        end
        T.catchUp(lk - 3)
        if T.ctx.firstBad then
            T.lines = nil
            if T.warned ~= trk.attempt then
                T.warned = trk.attempt
                local b = T.ctx.firstBad
                logLine(string.format("trajectory: private sim left your live line at %.2fs (live %.1f, %.1f vs private %.1f, %.1f)", b.k / 240, b.ex, b.ey, b.x, b.y))
                notify("trajectory", "lines off for this attempt, the private simulation left your live line at " .. string.format("%.2f", b.k / 240) .. "s", 8)
            end
            return
        end
        if T.S.state.dead then T.lines = nil; return end
        T.lines = T.rollout()
        T.hidden = nil
    end

    function T.loop()
        while cfg.traj do
            local t0 = os.clock()
            local ok, err = pcall(T.update)
            if not ok then
                T.errs = T.errs + 1
                logLine("trajectory error: " .. tostring(err):sub(1, 200))
                R.ctxs[T.S and T.S.tl or 0] = nil
                if T.errs >= 3 then
                    cfg.traj = false
                    notify("trajectory", "switched off after errors, press copy log and send it to me", 8)
                end
            end
            task.wait(math.max(0.1, (os.clock() - t0) * 1.2))
        end
        T.running = false
    end

    -- ---- drawing, once per frame, straight from the game's own camera numbers ----
    function T.draw()
        local ln, lyr = T.lines, M.CR and M.CR.layer
        if not ln or type(lyr) ~= "table" then T.hide(); return end
        local cv, world = lyr._cameraView, lyr.renderer and lyr.renderer.world
        if type(cv) ~= "table" or not world or not cv.unit then T.hide(); return end
        local lk = tickOf(lyr.state) or 0
        if lk < ln.k0 - 8 or lk > ln.k0 + 150 then T.hide(); return end
        if not T.gui() then return end
        local p, sz = world.AbsolutePosition, world.AbsoluteSize
        local ox, oy, h = p.X, p.Y, sz.Y
        local left, bottom, unit = cv.left, cv.bottom, cv.unit
        local passed = math.max(0, (lk - ln.k0) // 4)
        local mini = lyr.state.mini == true
        local hs, is = (mini and 18 or 30) * unit, (mini and 5.4 or 9) * unit
        T.hidden = nil
        for li = 1, 2 do
            local L, pool = ln.lines[li], T.pool[li]
            local nseg = #L.pts - 1
            for i = 1, math.max(nseg, #pool) do
                local f = pool[i]
                if i <= nseg and i > passed then
                    if not f then f = T.frame(COLS[li], false); pool[i] = f end
                    local a, b = L.pts[i], L.pts[i + 1]
                    local x1, y1 = ox + (a[1] - left) * unit, oy + h - (a[2] - bottom) * unit
                    local x2, y2 = ox + (b[1] - left) * unit, oy + h - (b[2] - bottom) * unit
                    local dx, dy = x2 - x1, y2 - y1
                    f.Position = UDim2.fromOffset((x1 + x2) / 2, (y1 + y2) / 2)
                    f.Size = UDim2.fromOffset(math.sqrt(dx * dx + dy * dy) + 1.5, 2.5)
                    f.Rotation = math.deg(atan2(dy, dx))
                    f.Visible = true
                elseif f then
                    f.Visible = false
                end
            end
            local bx = T.box[li]
            if not bx then
                bx = {red = T.frame(Color3.fromRGB(255, 30, 30), true), blue = T.frame(Color3.fromRGB(40, 60, 255), true)}
                T.box[li] = bx
            end
            local e = L.pts[#L.pts]
            local show = nseg > passed
            local ex, ey = ox + (e[1] - left) * unit, oy + h - (e[2] - bottom) * unit
            bx.red.Position, bx.red.Size, bx.red.Visible = UDim2.fromOffset(ex, ey), UDim2.fromOffset(hs, hs), show
            bx.blue.Position, bx.blue.Size, bx.blue.Visible = UDim2.fromOffset(ex, ey), UDim2.fromOffset(is, is), show
        end
    end

    game:GetService("RunService").Heartbeat:Connect(function()
        local ok, err = pcall(function()
            if cfg.traj then
                if not T.running then T.running = true; task.spawn(T.loop) end
                T.draw()
            elseif T.sg then
                T.destroy()
            end
        end)
        if not ok and T.drawErr ~= tostring(err) then
            T.drawErr = tostring(err)
            logLine("trajectory draw error: " .. T.drawErr:sub(1, 200))
        end
    end)
end

-- ---- ui ----
local function statusText()
    local live = R.live
    local hooked = R.hooked and "on" or "off"
    return string.format("level: %s | macro: %s | practice: %s | record: %s, play: %s | hooks %s | desyncs %d, max drift %.2f%s",
        L.info and L.info.name or "none yet", summary(live.macro), tostring(R.isPractice == true), tostring(live.rec), tostring(live.play),
        hooked, live.desyncs, live.maxDrift, R.err and (" | error: " .. R.err:sub(1, 80)) or "")
end

local infoTab = window:AddTab("InfoTab", {Text="info",  Icon="info"})
local mainTab = window:AddTab("MainTab", {Text="macro", Icon="play"})

local iL = infoTab:AddLeftGroupbox("IL", {Text="about"})
iL:AddLabel("IL1",{Text="<font color='#C41E3A'><b>geometry dash botplay</b></font> by woops &lt;3\n\nrecords your runs and plays them back on the exact physics tick, and can find the taps for a level by itself.\n\n<b>record</b>: open a level, turn it on and beat the level from the start. it switches to practice mode for you, dying is fine, the failed attempt after your checkpoint gets dropped. finishing the level saves the macro.\n<b>play macro</b>: restart the level and it replays the run.\n<b>find path</b>: searches the level inside a private copy of the game's physics and saves the taps it finds as a macro."})
iL:AddSeparator("ILS",{})
iL:AddLabel("IL2",{Text="<b>right shift</b> = open / close the menu\nevery level gets its own file in the <b>gdmacros</b> folder, named after the level"})

local mL = mainTab:AddLeftGroupbox("ML", {Text="macro"})
R.uiRec = mL:AddToggle("Record",{
    Text="record", Value=false,
    Tooltip="records your taps as the physics sees them, tick by tick. turn it on, restart the level from the beginning and beat it. dying in practice mode is fine, the macro keeps everything before your checkpoint. finishing saves the macro for this level",
    Callback=function(val)
        R.wantRec = val
        if val then
            R.wantPlay = false
            if R.uiPlay then R.uiPlay:SetValue(false) end
        end
    end,
})
R.uiPlay = mL:AddToggle("Play",{
    Text="play macro", Value=false,
    Tooltip="plays this level's macro on the exact ticks it was recorded on, every attempt. your own taps are ignored while it plays (see lock my taps)",
    Callback=function(val)
        R.wantPlay = val
        if val then
            R.wantRec = false
            if R.uiRec then R.uiRec:SetValue(false) end
        end
    end,
})
mL:AddToggle("AutoPractice",{
    Text="auto practice mode", Value=true,
    Tooltip="switches the level to practice mode by itself when you record or play, so you can die without losing the run",
    Callback=function(val) cfg.autoPractice = val end,
})
mL:AddToggle("PracticeOnly",{
    Text="practice mode only", Value=true,
    Tooltip="macro playback only runs inside practice mode, so bot runs don't count as real completions or rewards. turn it off and playback counts like a normal run, which can get you flagged",
    Callback=function(val) cfg.practiceOnly = val; R.practiceWarned = false end,
})
mL:AddToggle("LockTaps",{
    Text="lock my taps while playing", Value=true,
    Tooltip="drops your own presses while a macro plays. a finger on the screen counts as one more input and would ruin the run",
    Callback=function(val) cfg.lockTaps = val end,
})
mL:AddSlider("Nudge",{
    Text="timing nudge (ticks)", Min=-8, Max=8, Value=0, Step=1,
    Tooltip="shifts every playback input by this many physics ticks (1 tick = 1/240 s). playback is exact now, so leave it at 0 unless you want to experiment. the desync check is off while it isn't 0",
    Callback=function(v) cfg.nudge = v; R.live.nudge = v end,
})
mL:AddSeparator("MS",{})
mL:AddButton("SaveNow",{
    Text="save macro now",
    Tooltip="saves the macro in memory to this level's file. while you are recording it saves what you have so far as a partial macro",
    Callback=function()
        local live = R.live
        if live.rec and live.started and #live.ev > 0 and L.info then
            local m = buildRecorded(true)
            saveMacro(m, true, function(ok) notify("macro", ok and ("saved so far as a partial macro: " .. summary(m)) or "couldn't save the file", 4) end)
        elseif live.macro then
            local m = live.macro
            saveMacro(m, m.partial == true, function(ok) notify("macro", ok and ("saved: " .. summary(m)) or "couldn't save the file", 3) end)
        else
            notify("macro", "nothing to save yet", 3)
        end
    end,
})
mL:AddButton("ListMacros",{
    Text="list saved macros",
    Tooltip="shows the macro files in the gdmacros folder",
    Callback=function()
        onMain(function()
            local names = {}
            if listfiles then
                local ok, list = pcall(listfiles, MACRO_DIR)
                if ok and type(list) == "table" then
                    for _, f in ipairs(list) do
                        local n = tostring(f):match("([^/\\]+)%.json$")
                        if n and n:sub(1, 1) ~= "." then names[#names + 1] = n end
                    end
                end
            end
            if #names == 0 then
                notify("macro", "no saved macros yet", 3)
            else
                notify("macro", string.format("%d saved: %s", #names, table.concat(names, ", "):sub(1, 220)), 8)
            end
        end)
    end,
})
mL:AddButton("DeleteMacro",{
    Text="delete this level's macro",
    Tooltip="deletes the saved macro file of the level you are in (and its partial file), and forgets it in memory. recording or finding a path makes a new one",
    Callback=function()
        local info = L.info
        if not info then notify("macro", "open a level first", 3); return end
        R.live.macro = nil
        onMain(function()
            deleteFile(macroPath(info.key, false))
            deleteFile(macroPath(info.key, true))
            notify("macro", "deleted the macro files of " .. info.name, 4)
        end)
    end,
})
mL:AddButton("DeleteAll",{
    Text="delete ALL macro files",
    Tooltip="deletes everything in the gdmacros folder, including old level_<id> files from the first version. press it twice within 5 seconds",
    Callback=function()
        if os.clock() - (R.delAsk or -100) > 5 then
            R.delAsk = os.clock()
            notify("macro", "press delete ALL again within 5 seconds to wipe the gdmacros folder", 5)
            return
        end
        R.delAsk = nil
        R.live.macro = nil
        onMain(function()
            local n = 0
            if listfiles then
                local ok, list = pcall(listfiles, MACRO_DIR)
                if ok and type(list) == "table" then
                    for _, f in ipairs(list) do
                        local base = tostring(f):match("([^/\\]+)$") or ""
                        if tostring(f):sub(-5) == ".json" and base:sub(1, 1) ~= "." and deleteFile(f) then n = n + 1 end
                    end
                end
            end
            notify("macro", string.format("deleted %d macro files", n), 4)
        end)
    end,
})
mL:AddButton("Status",{
    Text="status",
    Tooltip="shows what the tool is doing right now: level, macro, practice mode, hooks, desync count",
    Callback=function() notify("status", statusText(), 8) end,
})
mL:AddButton("CopyLog",{
    Text="copy log",
    Tooltip="copies the tool's log to the clipboard, handy when you want to tell me what happened",
    Callback=function()
        local ok = false
        if setclipboard then ok = pcall(setclipboard, statusText() .. "\n" .. table.concat(logBuf, "\n")) end
        notify("log", ok and "copied" or "couldn't copy (no clipboard)", 3)
    end,
})

local pL = mainTab:AddRightGroupbox("PL", {Text="pathfinder"})
pL:AddButton("Find",{
    Text="find path",
    Tooltip="searches the level you are in from the start, in a private copy of the physics, and saves the taps it finds as this level's macro. it keeps going until it finds a way through, runs out of time, or you press stop. you can keep playing meanwhile. a notification every few seconds shows how far it got",
    Callback=function() P.wantRun = true end,
})
pL:AddButton("Stop",{
    Text="stop",
    Tooltip="stops the search (the furthest run it reached gets saved as a partial macro)",
    Callback=function() P.stop = true end,
})
pL:AddSlider("MaxCps",{
    Text="max clicks per second (0 = off)", Min=0, Max=30, Value=0, Step=1,
    Tooltip="humanize: no two clicks closer together than this allows. the search already prefers the route with the fewest clicks (it looks for the click that gets furthest), this just forbids routes that need spam. 0 = no limit. too low can make hard levels impossible",
    Callback=function(v) cfg.maxCps = v end,
})
pL:AddSlider("Budget",{
    Text="time limit (seconds)", Min=60, Max=3600, Value=900, Step=60,
    Tooltip="how long the search may run before it gives up",
    Callback=function(v) cfg.budget = v end,
})
pL:AddSlider("Slice",{
    Text="cpu per frame (ms)", Min=3, Max=30, Value=10, Step=1,
    Tooltip="how much of every frame the search may use. higher finishes sooner but makes the game stutter while it runs",
    Callback=function(v) cfg.slice = v end,
})
pL:AddToggle("Strict",{
    Text="avoid mode portals (baits)", Value=true,
    Tooltip="first tries to get through without ever changing game mode, so a cube portal in a wave level is treated as the trap it is. if no route exists that way it lets the mode change from the last portal it was stopped at",
    Callback=function(val) cfg.strict = val end,
})
pL:AddToggle("Bounds",{
    Text="stay inside the level", Value=true,
    Tooltip="throws away routes that leave the level's height range (flying off into the void after a reverse gravity portal counts as dying, not as a way through)",
    Callback=function(val) cfg.bounds = val end,
})
pL:AddToggle("Partial",{
    Text="save the furthest run if it fails", Value=true,
    Tooltip="saves how far it got as <level>_partial.json, which the macro tool can play so you can see where it got stuck",
    Callback=function(val) cfg.partial = val end,
})
pL:AddToggle("Verify",{
    Text="check against my live run first", Value=true,
    Tooltip="before searching, replays the attempt you just played (from the start of the level) in the private copy of the game and compares where the player is. if they differ, a search would be solving a different game, so it refuses and tells you. play the level from the start for a second before pressing find path. turn it off to search anyway",
    Callback=function(val) cfg.verify = val end,
})
pL:AddToggle("Traj",{
    Text="trajectory lines (beta)", Value=false,
    Tooltip="draws two lines on the game from the player: dark green is where you end up if you hold from now, lime is where you end up if you let go, with the hitbox where each one ends. it is the game's own physics, so orbs, pads, portals and speed changes count. needs an attempt that started at the very beginning of the level (no practice respawn) and switches itself off if the private simulation ever stops matching your live game. uses some cpu",
    Callback=function(val) cfg.traj = val end,
})
pL:AddSeparator("PS",{})
pL:AddButton("Dump",{
    Text="dump for claude",
    Tooltip="collects the live state, the level layout, the game's camera / renderer clues, its gui tree and a motion sample, so the trajectory overlay can be built from real numbers. open a level, let it run, press it and wait for the notification (a few seconds, more on a big level). saves gdmacros/_dump_<level>.txt and copies a short version to the clipboard. read only, it changes nothing in the game",
    Callback=function() P.wantDump = true end,
})
