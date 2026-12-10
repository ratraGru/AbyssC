--[[ AbyssE :: Auto Trip v19 ]]
print("[TRIP] script mulai (v19)")
local __ok, __err = xpcall(function()

local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local RS = game:GetService("ReplicatedStorage")
local okVU, VirtualUser = pcall(function() return game:GetService("VirtualUser") end)
if not okVU then VirtualUser = nil end
local LP = Players.LocalPlayer

local CFG = {
    arriveTol      = 30,    -- sampai kalau y <= arriveY + arriveTol
    stillTime      = 0.6,   -- harus diam segini lama baru dianggap sampai
    rideTimeout    = 120,
    endStill       = 2.5,   -- berhenti total segini lama (di mana pun) = rappel dianggap selesai
    activateDist   = 6.8,
    holdZero       = 0.07,
    noclipOffDelay = 1.5,   -- jeda sebelum noclip dimatiin pas rappel
    scanRadius     = 30,
    loopDelay      = 2.5,   -- jeda setelah respawn sebelum siklus berikutnya

    -- patroli setelah sampai dasar (cari trigger "End of Expedition")
    finishEvent    = "TripFinishedEvent",  -- RemoteEvent di ReplicatedStorage
    finishGui      = "TripFinishGui",      -- ScreenGui di PlayerGui
    paceCandidates = {                     -- titik patroli, diambil yang terdekat dari titik akhir
        Vector3.new(-155, -2093, -74),
        Vector3.new(-126.0, -2091.7, -51.8),
    },
    walkRadius      = 3.5,  -- dianggap sampai kalau jarak (XZ) <= ini
    paceTimeout     = 90,   -- batas patroli kalau tulisan ga muncul-muncul
    afterFinishWait = { 2, 3 }, -- jeda setelah tulisan muncul sebelum respawn
}

local V = Vector3.new

-- ================= alur =================
-- need       : noclip harus ON selama step ini
-- noclipAfter: nyalain noclip setelah tp + tunggu
-- noclipOff  : (rappel) matiin noclip CFG.noclipOffDelay detik setelah mulai meluncur
-- wait       : tunggu (detik) setelah sampai di koordinat
local STEPS = {
    { kind = "tp",      label = "TP #1",     pos = V(-70, 158, -190) },
    { kind = "rappel",  label = "RAPPEL #1", pos = V(-70, 158, -190),   arriveY = 5 },
    { kind = "tp",      label = "TP #2",     pos = V(-72, 5, -187) },
    { kind = "rappel",  label = "RAPPEL #2", pos = V(-72, 5, -187),     arriveY = -273 },
    { kind = "tp",      label = "TP #3",     pos = V(-167, -273, -359), wait = 1.5, noclipAfter = true },
    { kind = "tp",      label = "TP #4",     pos = V(-202, -279, -361), need = true },
    { kind = "rappel",  label = "RAPPEL #3", pos = V(-202, -279, -361), arriveY = -612, need = true, noclipOff = true },
    { kind = "tp",      label = "TP #5",     pos = V(-362, -612, -311), need = true, wait = 1.5 },
    { kind = "tp",      label = "TP #6",     pos = V(-357, -625, -281), need = true },
    { kind = "rappel",  label = "RAPPEL #4", pos = V(-357, -625, -281), arriveY = -1427, need = true, noclipOff = true },
    { kind = "tp",      label = "TP #7",     pos = V(-102, -1427, -92), wait = 1.5, noclipAfter = true },
    { kind = "tp",      label = "TP #8",     pos = V(-104, -1428, -63), need = true },
    { kind = "rappel",  label = "RAPPEL #5", pos = V(-104, -1428, -63), arriveY = -2093, need = true, noclipOff = true },
    { kind = "tp",      label = "TP #9",     pos = V(-134, -2093, -97), wait = 5 },
    { kind = "pace",    label = "PATROLI",   pos = V(-134, -2093, -97) },
    { kind = "respawn", label = "RESPAWN" },
}

-- ================= state =================
local running, riding, intentional = false, false, false
local noclipping, zeroHold, loopOn = false, true, false
local cycles = 0
local antiAfk = true
local finished, finishConn = false, nil
local noclipOrigin = {}
local curStep, lastPos = 0, nil
local noclipConn
local statusLbl, stepLbl, btnStart, btnNoclip, btnHold, btnLoop, btnAfk

local function getHum()
    local c = LP.Character
    return c and c:FindFirstChildOfClass("Humanoid")
end
local function root()
    local c = LP.Character
    return c and c:FindFirstChild("HumanoidRootPart")
end
local function alive()
    local h = getHum()
    return running and h and h.Parent and h.Health > 0
end

local logLines = {}
local function log(t)
    print("[TRIP]", t)
    table.insert(logLines, t)
    if #logLines > 3 then table.remove(logLines, 1) end
    if statusLbl then statusLbl.Text = table.concat(logLines, "\n") end
end

-- ================= noclip =================
local function noclipFrame()
    local c = LP.Character
    if not c then return end
    for _, d in ipairs(c:GetDescendants()) do
        if d:IsA("BasePart") then
            if noclipOrigin[d] == nil then noclipOrigin[d] = d.CanCollide end
            d.CanCollide = false
        end
    end
end

local function setNoclip(on)
    noclipping = on
    if btnNoclip then
        btnNoclip.Text = "NOCLIP: " .. (on and "ON" or "OFF")
        btnNoclip.BackgroundColor3 = on and Color3.fromRGB(46, 110, 60) or Color3.fromRGB(52, 52, 62)
    end
    if on then
        if not noclipConn then noclipConn = RunService.Stepped:Connect(noclipFrame) end
    else
        if noclipConn then noclipConn:Disconnect(); noclipConn = nil end
        for part, orig in pairs(noclipOrigin) do
            if part and part.Parent then part.CanCollide = orig end
        end
        noclipOrigin = {}
    end
end

local function setZeroHold(on)
    zeroHold = on
    if btnHold then
        btnHold.Text = "HOLD0: " .. (on and "ON" or "OFF")
        btnHold.BackgroundColor3 = on and Color3.fromRGB(46, 110, 60) or Color3.fromRGB(52, 52, 62)
    end
end

-- saat auto jalan + noclip ON + tidak meluncur: karakter melayang (ga jatuh / ga mati)
RunService.Heartbeat:Connect(function()
    local r = root()
    if not r then return end
    lastPos = r.Position
    if running and noclipping and not riding then
        r.AssemblyLinearVelocity = Vector3.zero
    end
end)

-- ================= helper =================
local function tpTo(pos)
    local r = root()
    if not r then return false end
    r.AssemblyLinearVelocity = Vector3.zero
    r.AssemblyAngularVelocity = Vector3.zero
    r.CFrame = CFrame.new(pos)
    return true
end

local function pause(sec)
    local t0 = os.clock()
    while os.clock() - t0 < sec and alive() do task.wait(0.05) end
end

local function waitUntil(fn, timeout)
    local t0 = os.clock()
    while os.clock() - t0 < timeout and alive() do
        if fn() then return true end
        task.wait(0.1)
    end
    return false
end

local function promptPos(pr)
    local p = pr.Parent
    if not p then return nil end
    if p:IsA("BasePart") then return p.Position end
    if p:IsA("Attachment") then return p.WorldPosition end
    return nil
end

local function distTo(pos)
    local r = root()
    if not (r and pos) then return math.huge end
    return (pos - r.Position).Magnitude
end

-- cari prompt "Rappel down" (ActionText) di sekitar titik. "Rappel up" diabaikan.
local function findCandidates(center)
    local list = {}
    for _, d in ipairs(workspace:GetDescendants()) do
        if d:IsA("ProximityPrompt") then
            local pos = promptPos(d)
            if pos then
                local at = string.lower(d.ActionText)
                local down = string.find(at, "down") or (d.Parent and d.Parent.Name == "prompt_top")
                local up = string.find(at, "up")
                if down and not up then
                    local dist = (pos - center).Magnitude
                    if dist <= CFG.scanRadius then
                        table.insert(list, { pr = d, dist = dist })
                    end
                end
            end
        end
    end
    table.sort(list, function(a, b) return a.dist < b.dist end)
    return list
end

local origHold = {}
local function press(pr, real)
    if origHold[pr] == nil then
        origHold[pr] = (pr.HoldDuration > 0) and pr.HoldDuration or 1
    end
    local hold
    if zeroHold and not real then
        pr.HoldDuration = 0
        hold = CFG.holdZero
    else
        pr.HoldDuration = origHold[pr]
        hold = origHold[pr] + 0.25
    end
    pr:InputHoldBegin()
    task.wait(hold)
    pr:InputHoldEnd()
end

-- hasil: ok | up | none | far | timeout | dead
local function tryRide(pr, s)
    local pp = promptPos(pr)
    if not pp then return "far" end

    if distTo(pp) > CFG.activateDist then
        for _ = 1, 2 do
            local r = root()
            if not r then return "dead" end
            local dir = Vector3.new(r.Position.X - pp.X, 0, r.Position.Z - pp.Z)
            if dir.Magnitude < 0.5 then dir = Vector3.new(1, 0, 0) end
            tpTo(pp + dir.Unit * 4.5 + Vector3.new(0, 2, 0))
            pause(0.25)
            if distTo(pp) <= CFG.activateDist then break end
        end
        if distTo(pp) > CFG.activateDist then return "far" end
    end

    -- hadap prompt
    local r = root()
    if r then
        local flat = Vector3.new(pp.X, r.Position.Y, pp.Z)
        if (flat - r.Position).Magnitude > 0.1 then r.CFrame = CFrame.lookAt(r.Position, flat) end
    end
    pause(0.15)
    if not alive() then return "dead" end

    -- tekan prompt (percobaan 2 = hold penuh kalau hold0 ga bikin gerak)
    local y0 = root().Position.Y
    riding = true
    local moved = false
    for try = 1, 2 do
        press(pr, try == 2)
        moved = waitUntil(function()
            local rr = root()
            return rr and math.abs(rr.Position.Y - y0) > 2.5
        end, 3.5)
        if moved or not alive() then break end
        if try == 1 then log("tidak gerak, coba hold penuh") end
    end
    if not moved then
        riding = false
        if not alive() then return "dead" end
        return "none"
    end

    pause(0.15)
    if not alive() then riding = false; return "dead" end

    -- salah arah (naik)
    if root().Position.Y > y0 - 1 then
        riding = false
        return "up"
    end

    -- meluncur turun. "diam" = kecepatan < 1.5 stud/detik
    local rideStart = os.clock()
    local offDone = not (s.noclipOff and noclipping)
    local lastY, lastT = root().Position.Y, os.clock()
    local still = 0

    while alive() and os.clock() - rideStart < CFG.rideTimeout do
        task.wait(0.1)
        local rr = root()
        if not rr then break end
        local now = os.clock()
        local dt = math.max(now - lastT, 0.01)
        local y = rr.Position.Y
        local isStill = (math.abs(y - lastY) / dt) < 1.5
        lastY, lastT = y, now

        if isStill then still += dt else still = 0 end

        -- matiin noclip setelah jeda, pas masih meluncur
        if not offDone and now - rideStart >= CFG.noclipOffDelay then
            setNoclip(false)
            offDone = true
            log("noclip OFF (meluncur)")
        end

        local inZone = y <= s.arriveY + CFG.arriveTol
        if (inZone and still >= CFG.stillTime) or still >= CFG.endStill then
            riding = false
            pause(0.3)
            if inZone then
                log(("sampai y=%d"):format(math.floor(y)))
            else
                log(("berhenti y=%d (target %d), lanjut"):format(math.floor(y), s.arriveY))
            end
            return "ok"
        end
    end
    riding = false
    if not alive() then return "dead" end
    return "timeout"
end

-- ================= step =================
local function stepTp(s)
    if s.need and not noclipping then setNoclip(true) end

    local ok = false
    for _ = 1, 3 do
        if not alive() then return false, "karakter mati/stop" end
        tpTo(s.pos)
        local t0 = os.clock()
        while alive() and os.clock() - t0 < 2.5 do
            task.wait(0.1)
            local r = root()
            if not r then break end
            if (r.Position - s.pos).Magnitude <= 20 then ok = true; break end
        end
        if ok then break end
        log("posisi melorot, tp ulang")
        -- kemungkinan masih nempel di tali: coba lepas dulu sebelum tp ulang
        local h = getHum()
        if h then
            h.Sit = false
            h:ChangeState(Enum.HumanoidStateType.Jumping)
        end
    end
    if not ok and alive() then
        log(("%s meleset %.0f stud, lanjut"):format(s.label, distTo(s.pos)))
    end

    if s.wait then pause(s.wait) end
    if not alive() then return false, "karakter mati/stop" end
    if s.noclipAfter and not noclipping then setNoclip(true); log("noclip ON") end
    return true
end

local function stepRappel(s)
    if not alive() then return false, "karakter mati/stop" end
    if s.need and not noclipping then setNoclip(true) end
    tpTo(s.pos)
    pause(0.4)

    -- prompt kadang belum ke-load pas baru sampai: cari terus sampai 4 detik
    local cands = findCandidates(s.pos)
    local t0 = os.clock()
    while #cands == 0 and alive() and os.clock() - t0 < 4 do
        task.wait(0.3)
        cands = findCandidates(s.pos)
    end
    if #cands == 0 then return false, "prompt 'Rappel down' tidak ketemu" end

    local c = cands[1]
    log(("%s: '%s' %.1f stud"):format(s.label, c.pr.ActionText, c.dist))
    waitUntil(function() return c.pr.Enabled end, 2)
    local res = tryRide(c.pr, s)
    if res == "ok" then return true end
    if res == "dead" then return false, "karakter mati/stop" end
    return false, "rappel " .. res
end

-- ===== deteksi "End of Expedition" =====
local function hookFinish()
    if finishConn then
        pcall(function() finishConn:Disconnect() end)
        finishConn = nil
    end
    local ev = RS:FindFirstChild(CFG.finishEvent)
    if ev and ev:IsA("RemoteEvent") then
        finishConn = ev.OnClientEvent:Connect(function() finished = true end)
        return true
    end
    return false
end

local function guiShown()
    local pg = LP:FindFirstChild("PlayerGui")
    local g = pg and pg:FindFirstChild(CFG.finishGui)
    local img = g and g:FindFirstChildWhichIsA("ImageLabel", true)
    return img ~= nil and img.Visible and img.ImageTransparency < 0.9
end

local function nearestPoint(from, list)
    local best, bd
    for _, p in ipairs(list) do
        local d = Vector3.new(p.X - from.X, 0, p.Z - from.Z).Magnitude
        if not bd or d < bd then best, bd = p, d end
    end
    return best
end

-- jalan bolak-balik: titik akhir <-> titik terdekat, sampai tulisan muncul
local function stepPace(s)
    if not finishConn then hookFinish() end
    local pts = { nearestPoint(s.pos, CFG.paceCandidates), s.pos }
    local i = 1
    local baseShown = guiShown() -- kalau GUI sudah keliatan dari awal, jangan dipercaya
    local t0 = os.clock()
    local got = false
    log("patroli: nunggu End of Expedition")

    while alive() and os.clock() - t0 < CFG.paceTimeout do
        if finished or (not baseShown and guiShown()) then got = true; break end

        local h, r = getHum(), root()
        if not (h and r) then break end

        local tgt = pts[i]
        local d = Vector3.new(r.Position.X - tgt.X, 0, r.Position.Z - tgt.Z).Magnitude
        if d <= CFG.walkRadius then
            i = i % #pts + 1
            tgt = pts[i]
        end
        h:MoveTo(tgt)
        task.wait(0.25)
    end

    if not alive() then return false, "karakter mati/stop" end
    if got then
        log("End of Expedition muncul")
    else
        log("tulisan tidak muncul (timeout), lanjut respawn")
    end

    local lo, hi = CFG.afterFinishWait[1], CFG.afterFinishWait[2]
    local w = lo + math.random() * (hi - lo)
    log(("respawn %.1f dtk lagi"):format(w))
    pause(w)
    if not alive() then return false, "karakter mati/stop" end
    return true
end

local function stepRespawn(s)
    if not alive() then return false, "mati sebelum respawn" end
    setNoclip(false)
    intentional = true
    local h = getHum()
    if h then h.Health = 0 end
    task.delay(1.5, function()
        local h2 = getHum()
        if h2 and h2.Health > 0 then h2:ChangeState(Enum.HumanoidStateType.Dead) end
    end)
    local t0 = os.clock()
    while running and os.clock() - t0 < 4 do
        local hh = getHum()
        if not hh or hh.Health <= 0 then return true end
        task.wait(0.1)
    end
    return false, "respawn tidak terpicu"
end

local function runStep(s)
    if s.kind == "tp" then return stepTp(s) end
    if s.kind == "rappel" then return stepRappel(s) end
    if s.kind == "pace" then return stepPace(s) end
    if s.kind == "respawn" then return stepRespawn(s) end
    return false, "kind tidak dikenal"
end

-- ================= UI =================
do
    local spots = { LP:WaitForChild("PlayerGui") }
    local okH, hui = pcall(function() return gethui and gethui() end)
    if okH and hui then table.insert(spots, hui) end
    for _, sp in ipairs(spots) do
        local oldGui = sp:FindFirstChild("AbyssTrip")
        if oldGui then oldGui:Destroy() end
    end
end

local gui = Instance.new("ScreenGui")
gui.Name = "AbyssTrip"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 999
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
pcall(function() gui.ScreenInsets = Enum.ScreenInsets.None end)
do
    local parent
    local okH, hui = pcall(function() return gethui and gethui() end)
    if okH and hui then parent = hui end
    if not parent then parent = LP:WaitForChild("PlayerGui") end
    local okP = pcall(function() gui.Parent = parent end)
    if not okP or not gui.Parent then gui.Parent = LP:WaitForChild("PlayerGui") end
    print("[TRIP] UI dipasang di: " .. gui.Parent:GetFullName())
end

local main = Instance.new("Frame")
main.Size = UDim2.fromOffset(260, 0)
main.Position = UDim2.fromOffset(12, 60)
main.AutomaticSize = Enum.AutomaticSize.Y
main.BackgroundColor3 = Color3.fromRGB(20, 20, 24)
main.BorderSizePixel = 0
main.Active = true
main.Parent = gui

local mc = Instance.new("UICorner")
mc.CornerRadius = UDim.new(0, 10)
mc.Parent = main

local ml = Instance.new("UIListLayout")
ml.Padding = UDim.new(0, 6)
ml.Parent = main

local head = Instance.new("Frame")
head.Size = UDim2.new(1, 0, 0, 32)
head.BackgroundTransparency = 1
head.LayoutOrder = 1
head.Parent = main

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -46, 0, 32)
title.Position = UDim2.fromOffset(10, 0)
title.BackgroundTransparency = 1
title.Font = Enum.Font.GothamBold
title.Text = "ABYSS AUTO TRIP"
title.TextSize = 12
title.TextXAlignment = Enum.TextXAlignment.Left
title.TextColor3 = Color3.fromRGB(200, 205, 215)
title.Parent = head

local minBtn = Instance.new("TextButton")
minBtn.Size = UDim2.fromOffset(32, 24)
minBtn.Position = UDim2.new(1, -38, 0, 4)
minBtn.BackgroundColor3 = Color3.fromRGB(40, 40, 48)
minBtn.Text = "-"
minBtn.TextSize = 15
minBtn.Font = Enum.Font.GothamBold
minBtn.TextColor3 = Color3.fromRGB(200, 205, 215)
minBtn.ZIndex = 3
minBtn.Parent = head
local minC = Instance.new("UICorner")
minC.CornerRadius = UDim.new(0, 6)
minC.Parent = minBtn

local body = Instance.new("Frame")
body.Size = UDim2.new(1, 0, 0, 0)
body.BackgroundTransparency = 1
body.LayoutOrder = 2
body.AutomaticSize = Enum.AutomaticSize.Y
body.Parent = main

local bl = Instance.new("UIListLayout")
bl.Padding = UDim.new(0, 6)
bl.Parent = body

local bp = Instance.new("UIPadding")
bp.PaddingLeft = UDim.new(0, 10)
bp.PaddingRight = UDim.new(0, 10)
bp.PaddingBottom = UDim.new(0, 10)
bp.PaddingTop = UDim.new(0, 4)
bp.Parent = body

local function mkBtn(t, h, c, parent)
    local b = Instance.new("TextButton")
    b.Size = UDim2.new(1, 0, 0, h)
    b.BackgroundColor3 = c
    b.Text = t
    b.TextColor3 = Color3.fromRGB(235, 238, 245)
    b.TextSize = 12
    b.Font = Enum.Font.GothamBold
    b.Parent = parent or body
    local u = Instance.new("UICorner")
    u.CornerRadius = UDim.new(0, 7)
    u.Parent = b
    return b
end

btnStart = mkBtn("START AUTO TRIP", 36, Color3.fromRGB(38, 96, 60))
local btnStop = mkBtn("STOP", 30, Color3.fromRGB(96, 48, 48))

local rowTog = Instance.new("Frame")
rowTog.Size = UDim2.new(1, 0, 0, 30)
rowTog.BackgroundTransparency = 1
rowTog.Parent = body

local rl = Instance.new("UIListLayout")
rl.FillDirection = Enum.FillDirection.Horizontal
rl.Padding = UDim.new(0, 6)
rl.Parent = rowTog

btnNoclip = mkBtn("NOCLIP: OFF", 30, Color3.fromRGB(52, 52, 62), rowTog)
btnNoclip.Size = UDim2.new(0.5, -3, 1, 0)
btnHold = mkBtn("HOLD0: ON", 30, Color3.fromRGB(46, 110, 60), rowTog)
btnHold.Size = UDim2.new(0.5, -3, 1, 0)

btnLoop = mkBtn("LOOP: OFF", 28, Color3.fromRGB(52, 52, 62))
btnAfk = mkBtn("ANTI-AFK: ON", 28, Color3.fromRGB(46, 110, 60))

stepLbl = Instance.new("TextLabel")
stepLbl.Size = UDim2.new(1, 0, 0, 14)
stepLbl.BackgroundTransparency = 1
stepLbl.Font = Enum.Font.Code
stepLbl.TextSize = 11
stepLbl.TextColor3 = Color3.fromRGB(150, 230, 170)
stepLbl.TextXAlignment = Enum.TextXAlignment.Left
stepLbl.Text = "idle"
stepLbl.Parent = body

statusLbl = Instance.new("TextLabel")
statusLbl.Size = UDim2.new(1, 0, 0, 56)
statusLbl.BackgroundTransparency = 1
statusLbl.Font = Enum.Font.Code
statusLbl.TextSize = 10
statusLbl.TextWrapped = true
statusLbl.TextXAlignment = Enum.TextXAlignment.Left
statusLbl.TextYAlignment = Enum.TextYAlignment.Top
statusLbl.TextColor3 = Color3.fromRGB(170, 175, 185)
statusLbl.Text = "siap"
statusLbl.Parent = body

local function paint()
    if curStep > 0 then
        stepLbl.Text = ("siklus %d | step %d/%d  %s"):format(cycles + 1, curStep, #STEPS, STEPS[curStep].label)
    else
        stepLbl.Text = ("idle | siklus selesai: %d"):format(cycles)
    end
end

-- ================= runner =================
local function waitForSpawn(timeout)
    local t0 = os.clock()
    while running and os.clock() - t0 < timeout do
        local h = getHum()
        if h and h.Parent and h.Health > 0 and root() then
            task.wait(0.5)
            return true
        end
        task.wait(0.1)
    end
    return false
end

local function finish()
    running, riding, intentional = false, false, false
    if finishConn then
        pcall(function() finishConn:Disconnect() end)
        finishConn = nil
    end
    setNoclip(false)
    btnStart.Text = "START AUTO TRIP"
    curStep = 0
    paint()
end

local function trip()
    if running then return end
    running, riding, intentional = true, false, false
    cycles = 0
    btnStart.Text = "RUNNING..."

    if not waitForSpawn(15) then
        log("karakter belum siap")
        finish()
        return
    end

    if not hookFinish() then
        print("[TRIP] RemoteEvent " .. CFG.finishEvent .. " tidak ketemu, pakai deteksi GUI aja")
    end

    while running do
        local failMsg
        finished = false -- reset penanda tiap siklus
        for i, s in ipairs(STEPS) do
            if not running then break end
            curStep = i
            paint()
            local ok, err = runStep(s)
            if not ok then
                local h = getHum()
                local y = lastPos and math.floor(lastPos.Y) or "?"
                if not running then
                    failMsg = ("dihentikan di step %d (%s)"):format(i, s.label)
                elseif (not h or h.Health <= 0) and not intentional then
                    failMsg = ("MATI di step %d (%s), y terakhir=%s"):format(i, s.label, tostring(y))
                else
                    failMsg = ("step %d (%s) gagal: %s"):format(i, s.label, tostring(err))
                end
                break
            end
        end

        if not running then
            if failMsg then log(failMsg) end
            break
        end

        if failMsg then
            -- gagal: kalau LOOP ON, lanjut ulang dari step 1; kalau OFF, berhenti
            if not loopOn then
                log(failMsg)
                break
            end
            log(failMsg .. " | ulang")
            riding = false
            if noclipping then setNoclip(false) end
            curStep = 0
            paint()
            local h = getHum()
            if not h or h.Health <= 0 then
                if not waitForSpawn(25) then
                    if running then log("gagal nunggu respawn") end
                    break
                end
            end
            intentional = false
            pause(CFG.loopDelay)
            if not running then break end
        else
            cycles += 1
            curStep = 0
            paint()

            if not loopOn then
                log("selesai")
                break
            end

            -- loop: tunggu respawn, jeda, lalu ulang dari step 1
            log(("siklus %d selesai, nunggu respawn"):format(cycles))
            if not waitForSpawn(25) then
                if running then log("gagal nunggu respawn") end
                break
            end
            intentional = false
            pause(CFG.loopDelay)
            if not running then break end
            log("loop: mulai siklus " .. (cycles + 1))
        end
    end
    finish()
end

-- ================= wiring =================
btnStart.Activated:Connect(function()
    if running then return end
    task.spawn(function()
        local ok, err = pcall(trip)
        if not ok then
            running = false
            riding = false
            setNoclip(false)
            btnStart.Text = "START AUTO TRIP"
            log("ERROR: " .. tostring(err))
        end
    end)
end)

btnStop.Activated:Connect(function()
    running = false
    log("stop diminta")
end)

btnNoclip.Activated:Connect(function() setNoclip(not noclipping) end)
btnHold.Activated:Connect(function() setZeroHold(not zeroHold) end)

btnAfk.Activated:Connect(function()
    antiAfk = not antiAfk
    btnAfk.Text = "ANTI-AFK: " .. (antiAfk and "ON" or "OFF")
    btnAfk.BackgroundColor3 = antiAfk and Color3.fromRGB(46, 110, 60) or Color3.fromRGB(52, 52, 62)
end)

-- Roblox ngirim Idled setelah ~20 menit tanpa input. Gerakan dari script
-- (TP / MoveTo) nggak dihitung sebagai input, jadi kita kirim input palsu.
LP.Idled:Connect(function()
    if not antiAfk then return end
    if not VirtualUser then log("anti-AFK: VirtualUser tidak tersedia"); return end
    local ok = pcall(function()
        VirtualUser:CaptureController()
        VirtualUser:ClickButton2(Vector2.new(0, 0))
    end)
    log(ok and "anti-AFK: input dikirim" or "anti-AFK: gagal kirim input")
end)

btnLoop.Activated:Connect(function()
    loopOn = not loopOn
    btnLoop.Text = "LOOP: " .. (loopOn and "ON" or "OFF")
    btnLoop.BackgroundColor3 = loopOn and Color3.fromRGB(46, 110, 60) or Color3.fromRGB(52, 52, 62)
end)

local collapsed = false
minBtn.Activated:Connect(function()
    collapsed = not collapsed
    body.Visible = not collapsed
    minBtn.Text = collapsed and "+" or "-"
end)

local drag, ds, sp
head.InputBegan:Connect(function(i)
    if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then
        drag, ds, sp = true, i.Position, main.Position
    end
end)
UIS.InputChanged:Connect(function(i)
    if drag and (i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseMovement) then
        main.Position = UDim2.new(sp.X.Scale, sp.X.Offset + (i.Position.X - ds.X), sp.Y.Scale, sp.Y.Offset + (i.Position.Y - ds.Y))
    end
end)
UIS.InputEnded:Connect(function(i)
    if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then drag = false end
end)

LP.CharacterAdded:Connect(function()
    task.wait(0.5)
    noclipOrigin = {}
    if noclipping then setNoclip(true) end
end)

-- ===== jaga panel tetap di dalam layar (portrait / landscape / rotasi) =====
local function fitMain()
    local cam = workspace.CurrentCamera
    if not cam then return end
    local vs = cam.ViewportSize
    if vs.X < 50 or vs.Y < 50 then return end
    local w = math.min(260, vs.X - 24)
    main.Size = UDim2.fromOffset(w, 0)
    task.wait()
    local ax, ay = main.AbsoluteSize.X, main.AbsoluteSize.Y
    local x = math.clamp(main.AbsolutePosition.X, 0, math.max(0, vs.X - ax))
    local y = math.clamp(main.AbsolutePosition.Y, 0, math.max(0, vs.Y - ay))
    main.Position = UDim2.fromOffset(x, y)
    print(("[TRIP] ui: layar %dx%d, panel %dx%d di (%d,%d)"):format(vs.X, vs.Y, ax, ay, x, y))
end

task.spawn(function()
    task.wait(0.3)
    fitMain()
    local cam = workspace.CurrentCamera
    if cam then
        cam:GetPropertyChangedSignal("ViewportSize"):Connect(function()
            task.wait(0.2)
            fitMain()
        end)
    end
end)

paint()
log("siap")
print("[TRIP] script selesai dimuat, UI siap")
end, function(e) return tostring(e) .. "\n" .. tostring(debug.traceback()) end)

if not __ok then
    warn("[TRIP] ERROR: " .. tostring(__err))
    pcall(function()
        local lp = game:GetService("Players").LocalPlayer
        local g = Instance.new("ScreenGui")
        g.Name = "AbyssTripError"
        g.ResetOnSpawn = false
        g.DisplayOrder = 1000
        local t = Instance.new("TextLabel")
        t.Size = UDim2.new(1, -20, 0, 200)
        t.Position = UDim2.fromOffset(10, 60)
        t.BackgroundColor3 = Color3.fromRGB(50, 0, 0)
        t.TextColor3 = Color3.new(1, 1, 1)
        t.TextWrapped = true
        t.TextSize = 12
        t.TextXAlignment = Enum.TextXAlignment.Left
        t.TextYAlignment = Enum.TextYAlignment.Top
        t.Text = "AbyssTrip ERROR:\n" .. tostring(__err)
        t.Parent = g
        local okH, hui = pcall(function() return gethui and gethui() end)
        g.Parent = (okH and hui) or lp:WaitForChild("PlayerGui")
    end)
end
