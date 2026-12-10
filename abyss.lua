--[[ AbyssE :: Auto Trip v20 ]]
print("[TRIP] script mulai (v20)")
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
    requireGui      = true, -- event cuma dihitung kalau tulisannya (GUI) beneran keliatan
    eventGuiWait    = 6,    -- setelah event, tunggu segini lama sampai GUI muncul; kalau nggak, event dianggap palsu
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
        btnNoclip.Text = "NOCLIP: " .. (on and "ON" 
